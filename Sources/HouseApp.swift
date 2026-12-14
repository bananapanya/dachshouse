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
        Window("DachsHouse", id: "house") {
            Content(model: model).frame(minWidth: 940, minHeight: 590)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(battery)
                .environmentObject(memory)
                .environmentObject(network)
                .onAppear {
                    delegate.model = model
                    delegate.battery = battery
                    delegate.memory = memory
                    delegate.network = network
                    model.start(memory: memory, battery: battery)
                    battery.start()
                    memory.start()
                    network.start()
                    delegate.openPage = { [model, openWindow] page in
                        model.switchPage(page)
                        openWindow(id: "house")
                        NSApp.activate()
                    }
                    widget.connect(model, memory, battery, network) { [weak owner = delegate] page in owner?.openPage?(page) }
                    DispatchQueue.main.async { Relocation.offer() }
                }
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }.defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("DachsHouse에 관하여") { showAbout() }
            }
            UpdateCommands()
            CommandGroup(after: .toolbar) {
                Button("닥스 위젯…") {
                    delegate.openPage?(.mac)
                    model.editingWidget = true
                }.keyboardShortcut("w", modifiers: [.command, .option, .shift])
                Button("내 Mac") { model.switchPage(.mac) }.keyboardShortcut("0")
                Button("Mac 관리") { delegate.openPage?(.care) }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("메모리") { model.switchPage(.memory) }.keyboardShortcut("9")
                Button("Mac 진단") { model.switchPage(.diagnosis) }.keyboardShortcut("d", modifiers: [.command, .shift])
                Button("활동 기록") { model.switchPage(.activity) }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("네트워크") { model.switchPage(.network) }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("백그라운드") { model.switchPage(.background) }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("저장 공간") { model.switchPage(.overview) }.keyboardShortcut("1")
                Button("설치 앱") { model.switchPage(.apps) }.keyboardShortcut("2")
                Button("빌드 캐시") { model.switchPage(.dev) }.keyboardShortcut("3")
                Button("AI 저장 공간") { model.switchPage(.agents) }.keyboardShortcut("4")
                Button("잔여 파일") { model.switchPage(.remains) }.keyboardShortcut("5")
                Button("폴더 정리") { model.switchPage(.tidy) }.keyboardShortcut("6")
                Button("휴지통") { model.switchPage(.trash) }.keyboardShortcut("7")
                Button("배터리") { model.switchPage(.battery) }.keyboardShortcut("8")
            }
            CommandGroup(replacing: .help) {
                Link("DachsHouse 웹페이지", destination: ProjectLink.website)
                Link("DachsHouse GitHub", destination: ProjectLink.repository)
                Link("문제 신고·제안", destination: ProjectLink.issues)
                Link("이메일 문의", destination: ProjectLink.contact)
                Divider()
                Link("DachsHouse 후원하기", destination: ProjectLink.sponsor)
            }
        }
        Settings {
            HouseSettings(model: model)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(memory).environmentObject(battery).environmentObject(network)
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .preferredColorScheme(model.appearance.scheme)
        }
        status(.dashboard, inserted: $model.dashboardInserted)
        status(.cpu, inserted: $memory.cpuMenuInserted)
        status(.memory, inserted: $memory.menuInserted)
        status(.disk, inserted: $model.diskMenuInserted)
        status(.battery, inserted: $battery.menuInserted)
        status(.network, inserted: $network.menuInserted)
    }

    private func status(_ metric: MenuMetric, inserted: Binding<Bool>) -> some Scene {
        MenuBarExtra(isInserted: inserted) {
            StatusPopup(metric: metric, model: model)
                .environment(\.dachsAge, model.menuOptions.age)
                .environmentObject(memory).environmentObject(battery).environmentObject(network)
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .preferredColorScheme(model.appearance.scheme)
        } label: {
            let output = MenuReadout(metric, model: model, memory: memory, battery: battery, network: network)
            if inserted.wrappedValue && model.menuOptions[metric].runs {
                RunnerLabel(metric: metric, age: model.menuOptions.age, color: model.menuOptions[metric] == .sprint,
                            value: output.text, pet: output.pet)
            } else {
                output.label
            }
        }.menuBarExtraStyle(.window)
    }
}

private struct RunnerLabel: View {
    let metric: MenuMetric
    let age: DachsAge
    let color: Bool
    let value: String?
    let pet: MenuPet?
    @ObservedObject private var stride = DachsStride.shared
    var body: some View {
        Image(nsImage: DachsRunner.image(age: age, color: color, frame: stride.frame, pet: pet))
            .renderingMode(color ? .original : .template)
            .accessibilityLabel(metric.title + " · 달리는 " + (pet?.name ?? "닥스"))
        if let value { Text(value).monospacedDigit() }
    }
}

struct HouseSettings: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MenuBarControls(model: model)
            Divider()
            Label("마지막 창을 닫을 때", systemImage: "macwindow").font(.headline)
            Picker("마지막 창을 닫을 때", selection: $model.closePolicy) {
                ForEach(WindowClosePolicy.allCases, id: \.self) { policy in Text(policy.label).tag(policy) }
            }.labelsHidden().pickerStyle(.radioGroup)
            Divider()
            Text("앱을 종료하면 기록과 알림, 예약한 폴더 자동 분류도 멈춰요. 계속 실행 중일 때는 Dock에서 다시 열거나 ⌘Q로 종료할 수 있어요.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(22).frame(width: 426, alignment: .leading).background(Ink.paper).tint(Ink.accent)
    }
}

enum ProjectLink {
    static let website = URL(string: "https://bananapanya.com/apps/dachshouse/")!
    static let repository = URL(string: "https://github.com/bananapanya/dachshouse")!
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
    let credits = NSMutableAttributedString(string: "Mac의 상태를 살펴보고 메모리, 저장 공간, 배터리를 관리하는 앱\n", attributes: base)
    let links = [("웹페이지", ProjectLink.website), ("GitHub", ProjectLink.repository),
                 ("문의", ProjectLink.contact), ("후원하기", ProjectLink.sponsor)]
    for (index, (title, url)) in links.enumerated() {
        if index > 0 { credits.append(NSAttributedString(string: "  ·  ", attributes: base)) }
        credits.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
    }
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
}
