import SwiftUI
import Combine

private struct WidgetDrag: NSViewRepresentable {
    let open: (CGPoint) -> Void

    final class Handle: NSView {
        var open: ((CGPoint) -> Void)?
        override var isFlipped: Bool { true }
        // Only a press belongs to this view. Otherwise it would hide the charts below from the pointer.
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .leftMouseDown ? super.hitTest(point) : nil
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { open?(convert(event.locationInWindow, from: nil)) }
            else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) { nsView.open = open }
}

private struct WidgetSurface: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var battery: BatteryMonitor
    let id: String
    let open: (Page) -> Void
    private var settings: Binding<WidgetOptions> {
        Binding(get: { model.widgetBoard[id] }, set: { model.widgetBoard[id] = $0 })
    }

    private func edit() {
        model.widgetBoard.selection = id
        open(model.page)
        model.editingWidget = true
    }
    let visibility: (Bool) -> Void
    @HouseState private var hovered = false

    var body: some View {
        WidgetCard(model: model, id: id)
            .overlay {
                WidgetDrag { point in
                    let page = model.widgetBoard[id].destination(at: point, hasBattery: battery.hasBattery)
                    if page == .care { model.care.section = .week }
                    open(page)
                }
            }
            .contextMenu {
                if settings.wrappedValue.design.usesContent {
                    Picker("표시 정보", selection: settings.content) {
                        ForEach(WidgetContent.allCases, id: \.self) { item in
                            Label(item.label, systemImage: item.icon).tag(item)
                        }
                    }
                }
                Picker("레이아웃", selection: settings.design) {
                    ForEach(WidgetLayout.allCases, id: \.self) { item in
                        Label(item.title, systemImage: item.symbol).tag(item)
                    }
                }
                Picker("스킨", selection: settings.skin) {
                    ForEach(WidgetSkin.scenes, id: \.self) { skin in Text(skin.title).tag(skin) }
                    Divider()
                    ForEach(WidgetSkin.tones, id: \.self) { skin in Text(skin.title).tag(skin) }
                }
                Picker("효과", selection: settings.decoration) {
                    ForEach(WidgetEffect.allCases, id: \.self) { effect in Text(effect.title).tag(effect) }
                }
                Divider()
                Toggle("작게", isOn: settings.compact)
                Toggle("항상 위에 표시", isOn: settings.floating)
                Button("위젯 편집…", action: edit)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 9) {
                    Button {
                        edit()
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .help("위젯 편집").accessibilityLabel("위젯 편집")
                    Button { model.widgetBoard[id].enabled = false } label: { Image(systemName: "xmark") }
                        .help("위젯 숨기기").accessibilityLabel("위젯 숨기기")
                }.buttonStyle(.plain).font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 9).padding(.vertical, 6).background(.regularMaterial, in: Capsule())
                    .padding(8).opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
            }
            .onContinuousHover { event in
                switch event {
                case .active(let point): hovered = point.y <= 40
                case .ended: hovered = false
                }
            }
            .background(WindowVisibility(changed: visibility))
    }
}

@MainActor final class WidgetController: ObservableObject {
    private var panels = [String: NSPanel]()
    private var frameNames = [String: String]()
    private var visible = Set<String>()
    private var observers = Set<AnyCancellable>()
    private var statusDisk = false

    func connect(_ model: HouseModel, _ memory: MemoryMonitor, _ battery: BatteryMonitor,
                 _ network: NetworkMonitor, open: @escaping (Page) -> Void) {
        guard observers.isEmpty else { return }
        let outputs = model.$showDashboard.combineLatest(model.$showDiskMenu, memory.$showCPUMenu, memory.$showMenu)
        model.$menuOptions.combineLatest(outputs, network.$showMenu, battery.$showMenu.combineLatest(battery.$reading))
            .receive(on: RunLoop.main)
            .map { options, shown, net, power in
                let items: [(MenuMetric, Bool)] = [(.dashboard, shown.0), (.disk, shown.1), (.cpu, shown.2), (.memory, shown.3),
                                                   (.network, net), (.battery, power.0 && battery.hasBattery)]
                return items.compactMap { metric, shown in shown ? options.runner(metric) : nil }
            }.removeDuplicates().sink { looks in
                MenuRunner.shared.run(looks)
            }.store(in: &observers)
        // Values gathered into the integrated item need the same readings as their own items. The mood icon, shown
        // only without them, needs CPU, memory and disk.
        model.$menuOptions.combineLatest(model.$showDashboard)
            .map { options, shown -> [Bool] in
                guard shown else { return [false, false, false] }
                let parts = options.parts, mood = parts.isEmpty && options[.dashboard] == .mood
                return [mood || parts.contains(.cpu) || parts.contains(.memory), mood || parts.contains(.disk), parts.contains(.network)]
            }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] needs in
                guard let self else { return }
                memory.statusSampling = needs[0]
                statusDisk = needs[1]
                model.statusDiskVisible = statusDisk || !visible.isEmpty
                network.display(.status, visible: needs[2])
            }.store(in: &observers)
        model.$widgetBoard.map(\.items).removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sync(model, memory, battery, network, open: open) }.store(in: &observers)
        model.arrangeWidgets.sink { [weak self] in
            guard let self else { return }
            var occupied = [CGRect]()
            for item in model.widgetBoard.items {
                guard let panel = panels[item.id], let screen = NSScreen.main else { continue }
                let rect = WidgetBoard.place(size: panel.frame.size, in: screen.visibleFrame, occupied: occupied)
                panel.setFrame(rect, display: true)
                panel.saveFrame(usingName: item.frameName)
                occupied.append(rect)
            }
        }.store(in: &observers)
    }

    private func sync(_ model: HouseModel, _ memory: MemoryMonitor, _ battery: BatteryMonitor,
                      _ network: NetworkMonitor, open: @escaping (Page) -> Void) {
        let items = model.widgetBoard.items
        let enabled = Set(items.filter(\.options.enabled).map(\.id))
        for id in Array(panels.keys) where !enabled.contains(id) {
            guard let window = panels.removeValue(forKey: id) else { continue }
            if let name = frameNames[id] { window.saveFrame(usingName: name) }
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            visible.remove(id)
        }
        for id in Array(frameNames.keys) where !items.contains(where: { $0.id == id }) {
            if let name = frameNames.removeValue(forKey: id) { NSWindow.removeFrame(usingName: name) }
        }
        // Even a widget that was hidden when the app launched may have a stored frame.
        for item in items { frameNames[item.id] = item.frameName }

        @MainActor func updateSampling(_ state: WidgetController) {
            let live = model.widgetBoard.items.contains {
                state.visible.contains($0.id) && $0.options.enabled && $0.options.design != .week
            }
            memory.display(.widget, visible: live)
            network.display(.widget, visible: model.widgetBoard.needsNetwork(visible: state.visible))
            model.statusDiskVisible = !state.visible.isEmpty || state.statusDisk
        }

        for item in items where item.options.enabled {
            let id = item.id, options = item.options
            let size = NSSize(width: options.width, height: options.height)
            let window: NSPanel
            if let existing = panels[id] { window = existing }
            else {
                let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1100, height: 700)
                let rect = WidgetBoard.place(size: size, in: screen, occupied: panels.values.map(\.frame))
                window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
                window.title = "닥스 위젯"
                window.isReleasedWhenClosed = false
                window.hidesOnDeactivate = false
                window.canHide = false // Hiding the app puts its window away, not what the user keeps on the desktop.
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = true
                window.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
                panels[id] = window
                let root = WidgetSurface(model: model, id: id, open: open) { [weak self, weak window] show in
                    guard let self, let window, self.panels[id] === window else { return }
                    if show { self.visible.insert(id) } else { self.visible.remove(id) }
                    updateSampling(self)
                }.environmentObject(memory).environmentObject(battery).environmentObject(network)
                    .environment(\.locale, Locale(identifier: "ko_KR"))
                let view = NSHostingView(rootView: root)
                view.sizingOptions = []
                window.contentView = view
                // Restoring by name moves the frame to the screen the panel was created on, so take back its own place.
                let saved = WidgetBoard.savedFrame(UserDefaults.standard.string(forKey: "NSWindow Frame " + item.frameName),
                                                   screens: NSScreen.screens.map(\.frame))
                window.setFrameAutosaveName(item.frameName)
                if let saved { window.setFrame(saved, display: true) }
                if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                    window.setFrame(rect, display: true)
                }
            }
            window.level = options.floating ? .floating : .normal
            if window.frame.size != size {
                let old = window.frame
                let new = NSRect(x: old.maxX - size.width, y: old.maxY - size.height, width: size.width, height: size.height)
                let area = (window.screen ?? NSScreen.main)?.visibleFrame
                window.setFrame(area.map { WidgetBoard.keep(new, inside: $0) } ?? new, display: true)
            }
            if !window.isVisible { window.orderFrontRegardless() }
        }
        updateSampling(self)
    }
}
