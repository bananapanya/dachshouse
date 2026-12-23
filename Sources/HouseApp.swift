import AppKit
import Combine
import SwiftUI

/// What one menu bar item shows. It publishes only when that changes.
@MainActor final class MenuFace: ObservableObject {
    struct Shown: Equatable {
        let output: MenuReadout
        let look: MenuRunner.Look?
        static func == (a: Shown, b: Shown) -> Bool {
            a.output.picture === b.output.picture && a.output.text == b.output.text && a.output.name == b.output.name &&
                a.output.inColor == b.output.inColor && a.look == b.look
        }
    }
    @Published fileprivate(set) var shown: Shown?
}

/// Owns the monitors on behalf of the scenes. A scene that reads a monitor is rebuilt on every sample, and SwiftUI
/// then sets every menu bar item again. macOS answers by redrawing the item and each of its per-display copies even
/// when the picture is the same object, and every copy makes SwiftUI set the item twice more. The scenes hear only
/// that an item was switched, and each item reads only its own face.
@MainActor final class HouseScenes: ObservableObject {
    let model: HouseModel, battery: BatteryMonitor, memory: MemoryMonitor, network: NetworkMonitor
    let faces = Dictionary(uniqueKeysWithValues: MenuMetric.allCases.map { ($0, MenuFace()) })
    var inserted: Set<MenuMetric> { Set(MenuMetric.allCases.filter { binding($0).wrappedValue }) }
    private(set) lazy var widget = WidgetController()
    private var changes = Set<AnyCancellable>()
    private var queued = false

    convenience init() {
        self.init(model: HouseModel(), battery: BatteryMonitor(), memory: MemoryMonitor(), network: NetworkMonitor())
    }

    init(model: HouseModel, battery: BatteryMonitor, memory: MemoryMonitor, network: NetworkMonitor) {
        self.model = model
        self.battery = battery
        self.memory = memory
        self.network = network
        for change in [model.objectWillChange, battery.objectWillChange, memory.objectWillChange, network.objectWillChange] {
            change.sink { [weak self] in self?.queue() }.store(in: &changes)
        }
        // A switch reaches the scenes in the turn it is made, not a turn later like the faces. MenuBarExtra writes the
        // item's visibility back through its binding whenever its scene updates, and a scene that had not heard of
        // the switch yet would undo it.
        for flip in [model.$showDashboard, model.$showDiskMenu, memory.$showCPUMenu, memory.$showMenu, battery.$showMenu,
                     battery.$hasBattery, network.$showMenu] {
            flip.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &changes)
        }
        refresh()
    }

    func binding(_ metric: MenuMetric) -> Binding<Bool> {
        MenuVisibility.binding(metric, model: model, memory: memory, battery: battery, network: network)
    }

    /// The objects announce a change before they make it, so the new values are read on the next turn.
    private func queue() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.refresh()
        }
    }

    func refresh() {
        let now = inserted
        for metric in MenuMetric.allCases {
            // An item that is switched off draws nothing.
            let shown = !now.contains(metric) ? nil : MenuFace.Shown(
                output: MenuReadout(metric, model: model, memory: memory, battery: battery, network: network),
                look: model.menuOptions.runner(metric))
            if let face = faces[metric], face.shown != shown { face.shown = shown }
        }
    }
}

#if !HOUSE_TESTS
@main
#endif
struct HouseApp: App {
    @NSApplicationDelegateAdaptor(HouseDelegate.self) private var delegate
    @StateObject private var scenes = HouseScenes()
    @Environment(\.openWindow) private var openWindow
    init() { Updates.shared.start() }
    var body: some Scene {
        let _ = start()
        let model = scenes.model
        Window("DachsHouse", id: "house") {
            housed(Content(model: model).frame(minWidth: 940, minHeight: 590), scheme: false)
                .onAppear { DispatchQueue.main.async { Relocation.offer() } }
        }.defaultSize(width: 1100, height: 700)
        .commands {
            HouseCommands(model: model) { delegate.openPage?($0) }
        }
        Settings { housed(HouseSettings(model: model), scheme: true) }
        status(.dashboard)
        status(.cpu)
        status(.memory)
        status(.disk)
        status(.battery)
        status(.network)
    }

    private func housed<V: View>(_ content: V, scheme: Bool) -> some View {
        Housed(model: scenes.model, scheme: scheme, content: content)
            .environmentObject(scenes.battery).environmentObject(scenes.memory).environmentObject(scenes.network)
            .environment(\.locale, Locale(identifier: "ko_KR"))
    }

    /// Runs with the first body, not with the window: macOS can reopen the app without one, for example at login,
    /// and the menu bar, widgets, alerts and scheduled sorting would wait until the user opened it.
    private func start() {
        guard delegate.model == nil else { return }
        let model = scenes.model, battery = scenes.battery, memory = scenes.memory, network = scenes.network
        delegate.model = model
        delegate.battery = battery
        delegate.memory = memory
        delegate.network = network
        // The scenes are still being built here, and starting publishes changes.
        DispatchQueue.main.async { [delegate, widget = scenes.widget, openWindow] in
            model.start(memory: memory, battery: battery)
            battery.start()
            memory.start()
            network.start()
            delegate.openPage = { page in
                if model.page != page { model.switchPage(page) }
                openWindow(id: "house")
                NSApp.activate()
            }
            widget.connect(model, memory, battery, network) { [weak delegate] page in delegate?.openPage?(page) }
        }
    }

    private func status(_ metric: MenuMetric) -> some Scene {
        MenuBarExtra(isInserted: scenes.binding(metric)) {
            housed(StatusPopup(metric: metric, model: scenes.model), scheme: true)
        } label: {
            if scenes.inserted.contains(metric), let face = scenes.faces[metric] { StatusLabel(metric: metric, face: face) }
        }.menuBarExtraStyle(.window)
    }
}

/// What every window takes from the model, read here so that the scenes do not have to.
private struct Housed<V: View>: View {
    @ObservedObject var model: HouseModel
    let scheme: Bool
    let content: V
    var body: some View {
        if scheme {
            content.environment(\.dachsAge, model.menuOptions.age).preferredColorScheme(model.scheme)
        } else {
            content.environment(\.dachsAge, model.menuOptions.age)
        }
    }
}

private struct StatusLabel: View {
    let metric: MenuMetric
    @ObservedObject var face: MenuFace
    var body: some View {
        if let shown = face.shown {
            if let look = shown.look {
                RunnerLabel(slot: metric.rawValue, name: shown.output.name, look: look, value: shown.output.text)
            } else {
                shown.output.label
            }
        }
    }
}

private struct RunnerLabel: View {
    let slot: String
    let name: String
    let look: MenuRunner.Look
    let value: String?
    @ObservedObject private var runner = MenuRunner.shared
    var body: some View {
        let frame = runner.frame
        let key = ["\(frame.map(String.init) ?? "empty")", look.age.rawValue, "\(look.color)", look.pet.map { "\($0)" } ?? "", name].joined(separator: "|")
        if let picture = MenuArt.stable("runner-" + slot, key: key, { MenuArt.named(frame.map(look.picture) ?? look.empty, name) }) {
            Image(nsImage: picture).renderingMode(look.color ? .original : .template)
        }
        if let value { Text(value).monospacedDigit() }
    }
}

struct HouseSettings: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        MenuBarControls(model: model, includesGeneral: true)
            .padding(20).frame(width: 460, alignment: .leading).background(Ink.paper)
    }
}

struct GeneralSettings: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("화면 모드", selection: $model.appearance) {
                    ForEach(AppearanceChoice.allCases, id: \.self) { choice in Text(choice.label).tag(choice) }
                }.pickerStyle(.segmented)
                ThemeSwatches(model: model)
                Toggle("사이드바에 아이콘만 표시", isOn: $model.compactSidebar)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
            VStack(alignment: .leading, spacing: 10) {
                Text("마지막 창을 닫을 때").font(.headline)
                Picker("마지막 창을 닫을 때", selection: $model.closePolicy) {
                    ForEach(WindowClosePolicy.allCases, id: \.self) { policy in Text(policy.label).tag(policy) }
                }.labelsHidden().pickerStyle(.radioGroup)
                Text("앱을 종료하면 측정, 알림, 자동 분류, 잠자기 방지가 중지됩니다.")
                    .font(.callout).foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
            UpdateSettings()
        }
    }
}

/// One small window per theme, in its own colors for the current light or dark mode.
struct ThemeSwatches: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("테마 색")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(HouseTheme.allCases, id: \.self) { theme in
                    let tone = theme.tone, chosen = theme == model.theme
                    let edge = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    Button { model.theme = theme } label: {
                        VStack(spacing: 4) {
                            HStack(spacing: 0) {
                                Color(tone.side).frame(width: 17)
                                VStack(alignment: .leading, spacing: 4) {
                                    Capsule().fill(Color(tone.accent)).frame(width: 24, height: 5)
                                    HStack(spacing: 2.5) {
                                        ForEach(0..<4, id: \.self) { index in
                                            Circle().fill(Color(tone.series[index])).frame(width: 5, height: 5)
                                        }
                                    }
                                }.padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                    .background(Color(tone.card), in: RoundedRectangle(cornerRadius: 4))
                                    .padding(5).background(Color(tone.paper))
                            }.frame(height: 40).clipShape(edge)
                                .overlay(edge.strokeBorder(chosen ? Ink.accent : Color.primary.opacity(0.14), lineWidth: chosen ? 2 : 1))
                            Text(theme.title).font(.caption.weight(chosen ? .semibold : .regular))
                                .foregroundStyle(chosen ? Color.primary : Color.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(theme.title).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
    }
}

enum ProjectLink {
    static let website = URL(string: "https://bananapanya.com/apps/dachshouse/")!
    static let repository = URL(string: "https://github.com/bananapanya/dachshouse")!
    static let guide = URL(string: repository.absoluteString + "#readme")!
    static let issues = repository.appendingPathComponent("issues")
    static let contact = URL(string: "mailto:contact@bananapanya.com?subject=DachsHouse%20%EB%AC%B8%EC%9D%98")!
    static let sponsor = URL(string: "https://github.com/sponsors/splatoon-git")!
}

@MainActor func showAbout() {
    let center = NSMutableParagraphStyle()
    center.alignment = .center
    center.paragraphSpacing = 6
    let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                               .foregroundColor: NSColor.labelColor, .paragraphStyle: center]
    let credits = NSMutableAttributedString(string: "Mac 상태 확인 및 파일 정리\n", attributes: base)
    let links = [("웹사이트", ProjectLink.website), ("GitHub", ProjectLink.repository),
                 ("문의", ProjectLink.issues), ("후원하기", ProjectLink.sponsor)]
    for (index, (title, url)) in links.enumerated() {
        if index > 0 { credits.append(NSAttributedString(string: "  ·  ", attributes: base)) }
        credits.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
    }
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
}
