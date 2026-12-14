import AppKit
import SwiftUI

extension MemoryPressure {
    var color: Color {
        switch self {
        case .normal: return Ink.colors[0]
        case .warning: return Ink.colors[1]
        case .critical: return .red
        case .unknown: return .secondary
        }
    }
}

private enum MemoryTab: String, CaseIterable {
    case apps = "앱 관리", processes = "내 프로세스", history = "사용 추이", settings = "설정"
}

struct MemoryView: View {
    @EnvironmentObject private var monitor: MemoryMonitor
    @HouseState private var tab = MemoryTab.apps
    private var surface: MemoryMonitor.Surface { tab == .apps || tab == .processes ? .memory : .summary }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PageTitle(title: "메모리", subtitle: monitor.reading?.pressure.advice ?? "앱별 사용량과 메모리 압력을 확인하세요.")
                Spacer()
                ActivityMonitorButton()
                Button { monitor.refresh() } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                    .buttonStyle(ActionStyle()).disabled(monitor.refreshing)
            }
            if let sample = monitor.reading {
                MemorySummary(sample: sample)
            } else {
                Text(monitor.refreshing ? "메모리 확인 중…" : "메모리를 읽을 수 없어요. 잠시 후 새로 고침을 눌러 보세요.")
                    .frame(maxWidth: .infinity).padding(24).panelStyle()
            }
            HStack {
                Picker("메모리 보기", selection: $tab) {
                    ForEach(MemoryTab.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 370)
                Spacer()
                if let sample = monitor.reading {
                    Label("\(sample.date.formatted(.dateTime.hour().minute().second()))  ·  설정 간격 \(monitor.interval)초",
                          systemImage: "clock.arrow.circlepath").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            switch tab {
            case .apps, .processes: MemoryList(showProcesses: tab == .processes)
            case .history: MemoryTrend()
            case .settings: MemorySettings()
            }
        }.padding(26)
            .onAppear { monitor.display(surface, visible: true) }
            .onChange(of: surface) { old, new in
                monitor.display(old, visible: false)
                monitor.display(new, visible: true)
            }
            .onDisappear { monitor.display(surface, visible: false) }
            .sheet(item: $monitor.result) { note in NoticeSheet(note: note) { monitor.result = nil } }
    }
}

private struct MemorySummary: View {
    let sample: MemoryReading
    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("사용 중", systemImage: "memorychip").font(.headline)
                    Spacer()
                    Circle().fill(sample.pressure.color).frame(width: 9)
                    Text("메모리 압력 " + sample.pressure.label).font(.headline)
                }
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(memoryText(sample.used)).font(.system(size: 34, weight: .semibold, design: .rounded)).tracking(-1)
                    Text("/  " + memoryText(sample.total)).font(.callout)
                    Spacer()
                    Text("\(sample.percent)%").font(.system(size: 22, weight: .semibold, design: .rounded))
                }
                MemoryBar(sample: sample)
                HStack {
                    key("앱", sample.app, 0, "앱과 프로세스에서 사용한 메모리 추정치")
                    Spacer()
                    key("와이어드", sample.wired, 2, "시스템이 RAM에 유지하는 메모리")
                    Spacer()
                    key("압축됨", sample.compressed, 1, "압축한 데이터를 보관하는 데 쓰는 RAM")
                }.font(.caption.monospacedDigit())
            }
            Divider()
            VStack(spacing: 13) {
                LabeledContent("사용 가능", value: memoryText(sample.available)).font(.headline)
                    .help("전체에서 사용 중인 양을 뺀 추정치로, 재사용할 수 있는 캐시도 포함돼요.")
                LabeledContent("캐시된 파일", value: memoryText(sample.cached))
                LabeledContent("스왑 사용", value: memoryText(sample.swapUsed))
                    .help("시동 디스크를 가상 메모리로 사용하는 양")
            }.font(.callout.monospacedDigit()).frame(width: 176)
        }.padding(.horizontal, 21).padding(.vertical, 17).frame(height: 148)
            .foregroundStyle(Ink.heroText)
            .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16))
    }
    private func key(_ name: String, _ bytes: Int64, _ index: Int, _ help: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Ink.colors[index]).frame(width: 7)
            Text(name + " " + memoryText(bytes))
        }.lineLimit(1).minimumScaleFactor(0.8).help(help)
    }
}

private struct MemoryBar: View {
    let sample: MemoryReading
    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / Double(sample.total)
            HStack(spacing: 0) {
                Rectangle().fill(Ink.colors[0]).frame(width: unit * Double(sample.app))
                Rectangle().fill(Ink.colors[2]).frame(width: unit * Double(sample.wired))
                Rectangle().fill(Ink.colors[1]).frame(width: unit * Double(sample.compressed))
            }
        }.frame(height: 10).background(.primary.opacity(0.1)).clipShape(Capsule()).accessibilityHidden(true)
    }
}

private struct MemorySettings: View {
    @EnvironmentObject private var monitor: MemoryMonitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Label("메뉴 막대", systemImage: "menubar.rectangle").font(.headline)
                        Spacer()
                        Picker("표시할 값", selection: $monitor.menuValue) {
                            ForEach(MemoryMenuValue.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                        }.fixedSize().disabled(!monitor.showMenu)
                        Toggle("메모리 표시", isOn: $monitor.showMenu).toggleStyle(.switch).controlSize(.small)
                    }
                    Divider()
                    HStack {
                        Label("새로 고침", systemImage: "clock.arrow.circlepath").font(.headline)
                        Spacer()
                        Picker("새로 고침 간격", selection: $monitor.interval) {
                            ForEach(MemoryMonitor.intervals, id: \.self) { value in Text("\(value)초").tag(value) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 240)
                    }
                    Text("내 Mac, 메모리 화면과 팝업이 보일 때 적용돼요. 창을 닫은 뒤 계속 실행할지는 DachsHouse 설정(⌘,)에서 고를 수 있어요.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(16).panelStyle()
                VStack(alignment: .leading, spacing: 12) {
                    Label("메모리 알림", systemImage: "bell").font(.headline)
                    HStack {
                        alertPicker(.pressure, title: "압력")
                        Spacer()
                        alertPicker(.percent, title: "사용률")
                        Spacer()
                        alertPicker(.app, title: "앱 한 개당")
                    }
                    Text("앱 실행 중 기준을 넘어설 때 알려 드려요. 앱별 알림을 켜면 백그라운드에서도 앱 사용량을 확인해요. 자동으로 종료하는 앱은 없어요.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let error = monitor.alertError { Text(error).font(.caption).foregroundStyle(Ink.clay) }
                }.padding(16).panelStyle()
                VStack(alignment: .leading, spacing: 12) {
                    Label("종료 보호", systemImage: "shield").font(.headline)
                    Text("앱 관리에서 방패를 누르면 이 목록에 추가돼요. Finder와 DachsHouse는 항상 보호돼요.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(monitor.protectedApps.keys.sorted(), id: \.self) { bundle in
                        HStack {
                            Text(monitor.protectedApps[bundle] ?? bundle)
                            Text(bundle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button("보호 해제") { monitor.protect(bundle, name: nil) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panelStyle()
            }
        }
    }
    private func alertPicker(_ alert: MemoryAlert, title: String) -> some View {
        Picker(title, selection: Binding(get: { monitor.alerts[alert] ?? 0 },
                                         set: { value in Task { await monitor.setAlert(alert, level: value) } })) {
            ForEach([0] + alert.levels, id: \.self) { level in Text(alert.label(level)).tag(level) }
        }.fixedSize()
    }
}

struct MemoryMenu: View {
    let model: HouseModel
    @EnvironmentObject private var monitor: MemoryMonitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sample = monitor.reading {
                HStack {
                    Label("메모리", systemImage: "memorychip").font(.headline)
                    Spacer()
                    Circle().fill(sample.pressure.color).frame(width: 8)
                    Text("압력 " + sample.pressure.label).font(.callout)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(memoryText(sample.used)).font(.system(size: 26, weight: .semibold, design: .rounded))
                    Text("/ " + memoryText(sample.total)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(sample.percent)%").font(.headline)
                }.foregroundStyle(Ink.heroText)
                MemoryBar(sample: sample)
                HStack {
                    Text("사용 가능 " + memoryText(sample.available))
                    Spacer()
                    Text("스왑 " + memoryText(sample.swapUsed))
                }.font(.caption).foregroundStyle(.secondary)
            } else { Text("메모리 확인 중…") }
            Divider()
            ForEach(monitor.groups.prefix(4)) { group in
                Button {
                    dismiss()
                    model.switchPage(.mac)
                    model.appFocus = AppFocus(group)
                    openWindow(id: "house")
                    NSApp.activate()
                } label: {
                    HStack {
                        AppLogo(url: group.app.url, size: 20)
                        Text(group.app.name).lineLimit(1)
                        Spacer()
                        Text(memoryText(group.bytes)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
            .background(WindowVisibility { monitor.display(.menu, visible: $0) })
            .onDisappear { monitor.display(.menu, visible: false) }
    }
}
