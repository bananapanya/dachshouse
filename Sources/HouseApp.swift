import AppKit
import SwiftUI

#if !HOUSE_TESTS
@main
#endif
struct HouseApp: App {
    @NSApplicationDelegateAdaptor(HouseDelegate.self) private var delegate
    @StateObject var model = HouseModel()
    @StateObject var battery = BatteryMonitor()
    @StateObject var memory = MemoryMonitor()
    @StateObject var network = NetworkMonitor()
    @StateObject private var widget = WidgetController()
    @Environment(\.openWindow) private var openWindow
    init() { Updates.shared.start() }
    var body: some Scene {
        let _ = start()
        Window("DachsHouse", id: "house") {
            Content(model: model).frame(minWidth: 940, minHeight: 590)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(battery)
                .environmentObject(memory)
                .environmentObject(network)
                .onAppear { DispatchQueue.main.async { Relocation.offer() } }
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }.defaultSize(width: 1100, height: 700)
        .commands {
            HouseCommands(model: model) { delegate.openPage?($0) }
        }
        Settings {
            HouseSettings(model: model)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(memory).environmentObject(battery).environmentObject(network)
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .preferredColorScheme(model.scheme)
        }
        status(.dashboard, inserted: $model.dashboardInserted)
        status(.cpu, inserted: $memory.cpuMenuInserted)
        status(.memory, inserted: $memory.menuInserted)
        status(.disk, inserted: $model.diskMenuInserted)
        status(.battery, inserted: $battery.menuInserted)
        status(.network, inserted: $network.menuInserted)
    }

    /// Runs with the first body, not with the window: macOS can reopen the app without one, for example at login,
    /// and the menu bar, widgets, alerts and scheduled sorting would wait until the user opened it.
    private func start() {
        guard delegate.model == nil else { return }
        delegate.model = model
        delegate.battery = battery
        delegate.memory = memory
        delegate.network = network
        // The scenes are still being built here, and starting publishes changes.
        DispatchQueue.main.async { [delegate, model, battery, memory, network, widget, openWindow] in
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

    private func status(_ metric: MenuMetric, inserted: Binding<Bool>) -> some Scene {
        MenuBarExtra(isInserted: inserted) {
            StatusPopup(metric: metric, model: model)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(memory).environmentObject(battery).environmentObject(network)
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .preferredColorScheme(model.scheme)
        } label: {
            let output = MenuReadout(metric, model: model, memory: memory, battery: battery, network: network)
            if inserted.wrappedValue, let look = model.menuOptions.runner(metric) {
                RunnerLabel(name: output.name, look: look, value: output.text)
            } else {
                output.label
            }
        }.menuBarExtraStyle(.window)
    }
}

private struct RunnerLabel: View {
    let name: String
    let look: MenuRunner.Look
    let value: String?
    @ObservedObject private var runner = MenuRunner.shared
    var body: some View {
        Image(nsImage: MenuArt.named(runner.frame.map(look.picture) ?? look.empty, name))
            .renderingMode(look.color ? .original : .template)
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
