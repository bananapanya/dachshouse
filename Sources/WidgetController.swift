import SwiftUI
import Combine

private struct WidgetDrag: NSViewRepresentable {
    let open: () -> Void

    final class Handle: NSView {
        var open: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { open?() }
            else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) { nsView.open = open }
}

private struct WidgetSurface: View {
    @ObservedObject var model: HouseModel
    let open: (Page) -> Void
    let visibility: (Bool) -> Void
    @HouseState private var hovered = false

    var body: some View {
        WidgetCard(model: model)
            .overlay { WidgetDrag { open(model.widget.content.page) } }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 9) {
                    Button {
                        open(.mac)
                        model.editingWidget = true
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .help("위젯 꾸미기").accessibilityLabel("위젯 꾸미기")
                    Button { model.widget.enabled = false } label: { Image(systemName: "xmark") }
                        .help("위젯 숨기기").accessibilityLabel("위젯 숨기기")
                }.buttonStyle(.plain).font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 9).padding(.vertical, 6).background(.regularMaterial, in: Capsule())
                    .padding(8).opacity(hovered ? 1 : 0)
            }
            .onHover { hovered = $0 }
            .background(WindowVisibility(changed: visibility))
    }
}

@MainActor final class WidgetController: ObservableObject {
    private var panel: NSPanel?
    private var observers = Set<AnyCancellable>()
    private var visible = false
    private var status = false
    private var token = UUID()

    func connect(_ model: HouseModel, _ memory: MemoryMonitor, _ battery: BatteryMonitor,
                 _ network: NetworkMonitor, open: @escaping (Page) -> Void) {
        guard observers.isEmpty else { return }
        model.$menuOptions.combineLatest(model.$showDashboard)
            .map { $1 && $0[.dashboard] == .mood }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                status = value
                memory.statusSampling = value
                model.statusDiskVisible = value || visible
            }.store(in: &observers)
        model.$widget.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] options in
            guard let self else { return }
            @MainActor func display(_ show: Bool) {
                self.visible = show
                memory.display(.widget, visible: show)
                network.display(.widget, visible: show && model.widget.content == .network)
                model.statusDiskVisible = show || self.status
            }
            guard options.enabled else {
                token = UUID()
                if let panel { panel.saveFrame(usingName: "DachsWidget"); panel.orderOut(nil) }
                panel = nil
                display(false)
                return
            }
            let size = NSSize(width: options.width, height: options.height)
            let window: NSPanel
            if let panel { window = panel }
            else {
                let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1100, height: 700)
                let rect = NSRect(x: frame.maxX - size.width - 24, y: frame.maxY - size.height - 24,
                                  width: size.width, height: size.height)
                window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
                window.title = "닥스 위젯"
                window.isReleasedWhenClosed = false
                window.hidesOnDeactivate = false
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = true
                window.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
                let stamp = token
                let root = WidgetSurface(model: model, open: open) { [weak self] value in
                    guard let self, self.token == stamp else { return }
                    display(value)
                }.environmentObject(memory).environmentObject(battery).environmentObject(network)
                    .environment(\.locale, Locale(identifier: "ko_KR"))
                let view = NSHostingView(rootView: root)
                view.sizingOptions = []
                window.contentView = view
                window.setFrameAutosaveName("DachsWidget")
                panel = window
            }
            window.level = options.floating ? .floating : .normal
            if window.frame.size != size {
                let old = window.frame
                let new = NSRect(x: old.maxX - size.width, y: old.maxY - size.height, width: size.width, height: size.height)
                window.setFrame(window.constrainFrameRect(new, to: window.screen ?? NSScreen.main), display: true)
            }
            if !window.isVisible { window.orderFrontRegardless() }
            display(visible)
        }.store(in: &observers)
    }
}
