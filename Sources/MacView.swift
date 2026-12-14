import AppKit
import SwiftUI

struct ActivityMonitorButton: View {
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            Button { NSWorkspace.shared.open(url) } label: { Label("활성 상태 보기", systemImage: "arrow.up.right") }
                .buttonStyle(ActionStyle())
        }
    }
}

struct MacView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var network: NetworkMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @HouseState private var editingMenu = false
    @HouseState private var byCPU = false
    private var leaders: [MemoryGroup] {
        if !byCPU { return Array(memory.groups.prefix(4)) }
        let usage = memory.appCPU.current
        return Array(memory.groups.filter { usage[$0.id] != nil }.sorted {
            (usage[$0.id] ?? 0) > (usage[$1.id] ?? 0)
        }.prefix(4))
    }
    private var advice: String {
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical { return "발열이 높아요. 무거운 작업을 잠시 멈춰 보세요." }
        guard let sample = memory.reading else {
            return memory.refreshing ? "메모리 상태를 확인하고 있어요." : "메모리를 읽지 못했어요. 새로 고침을 눌러 보세요."
        }
        if sample.pressure == .critical || sample.pressure == .warning {
            return "메모리 압력 \(sample.pressure.label) · 사용량이 큰 앱을 확인하세요."
        }
        if let disk = model.disk, disk.total > 0, disk.free < disk.total / 20 {
            return "여유 공간이 5% 미만이에요. 저장 공간을 확인하세요."
        }
        if let reading = battery.reading, reading.state == .discharging, let level = reading.level, level <= 10 {
            return "배터리가 \(level)% 남았어요. 전원을 연결하세요."
        }
        return sample.pressure == .normal ? "메모리 압력이 정상이에요. 지금은 정리할 필요가 없어요." : sample.pressure.advice
    }
    private var description: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return [CPULoad.chip, memoryText(Int64(ProcessInfo.processInfo.physicalMemory)) + " 메모리",
                "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"]
            .compactMap { $0 }.joined(separator: "   ·   ")
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    PageTitle(title: "내 Mac", subtitle: advice)
                    Spacer()
                    Button { model.editingWidget = true } label: { Label("위젯", systemImage: "rectangle.grid.2x2") }
                        .buttonStyle(ActionStyle())
                    Button { editingMenu.toggle() } label: { Label("메뉴 막대", systemImage: "menubar.rectangle") }
                        .buttonStyle(ActionStyle())
                        .popover(isPresented: $editingMenu) {
                            MenuBarControls(model: model).environmentObject(memory).environmentObject(battery).environmentObject(network)
                                .padding(16).frame(width: 406).background(Ink.paper)
                        }
                    Button { model.switchPage(.diagnosis) } label: { Label("Mac 진단", systemImage: "stethoscope") }
                        .buttonStyle(ActionStyle())
                    Button {
                        model.refreshCapacity()
                        memory.refresh()
                        battery.refresh()
                    } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                        .buttonStyle(ActionStyle()).disabled(memory.refreshing)
                }
                CPUOverview(cpu: memory.cpu, measuredAt: memory.cpuDate, description: description)
                HStack(spacing: 13) {
                    let sample = memory.reading
                    tile(.memory, value: memoryText(sample?.used), suffix: "사용 중",
                         fraction: sample.map { Double($0.used) / Double($0.total) }, color: Ink.colors[0],
                         caption: sample.map { "압력 \($0.pressure.label)  ·  \(memoryText($0.available)) 사용 가능" } ?? "측정 대기 중",
                         measuredAt: sample?.date)
                    let disk = model.disk
                    tile(.overview, value: disk.map { diskText($0.free) } ?? "—", suffix: "여유",
                         fraction: disk.map { 1 - Double($0.free) / Double($0.total) }, color: Ink.colors[2],
                         caption: disk.map { "전체 \(diskText($0.total))  ·  \(diskText(max(0, $0.total - $0.free))) 사용 중" } ?? "용량 확인 불가",
                         measuredAt: disk?.date)
                    if let reading = battery.reading {
                        tile(.battery, value: reading.levelText, suffix: reading.state == .charging ? "충전 중" : "잔량",
                             fraction: reading.level.map { Double($0) / 100 }, color: Ink.colors[1],
                             caption: reading.estimate ?? reading.state.rawValue, measuredAt: reading.date)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("사용량이 높은 앱").font(.system(size: 18, weight: .bold))
                        Picker("앱 정렬", selection: $byCPU) {
                            Text("메모리").tag(false)
                            Text("CPU").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 146)
                        Spacer()
                        Button { model.switchPage(.memory) } label: { Label("메모리 관리", systemImage: "arrow.right") }
                            .buttonStyle(ActionStyle(primary: true))
                    }
                    VStack(spacing: 0) {
                        let apps = leaders
                        if byCPU && apps.isEmpty && !memory.groups.isEmpty {
                            Text("두 번째 측정부터 앱별 CPU 사용률이 표시돼요.").foregroundStyle(.secondary).padding(20)
                        } else if memory.groups.isEmpty {
                            Text(memory.refreshing ? "앱 확인 중…" : "실행 중인 앱의 사용량을 읽을 수 없어요.")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(20)
                        }
                        ForEach(apps) { group in
                            if group.id != apps.first?.id { Divider().padding(.leading, 50) }
                            Button { model.appFocus = AppFocus(group) } label: {
                                HStack(spacing: 12) {
                                    AppLogo(url: group.app.url, size: 26)
                                    Text(group.app.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("CPU " + cpuPercent(memory.appCPU.current[group.id]))
                                        .font(.callout.monospacedDigit()).frame(width: 83, alignment: .trailing)
                                        .help("코어 한 개가 100%예요. 하위 프로세스 사용량을 포함해요.")
                                    if let change = memory.baseline?.change(for: group) {
                                        Text(memoryChangeText(change.bytes)).font(.caption.monospacedDigit())
                                            .foregroundStyle(change.bytes > 0 ? Ink.clay : .secondary)
                                            .frame(width: 88, alignment: .trailing).help(dayTime(change.date) + " 기준")
                                    }
                                    if byCPU {
                                        TrendLine.cpu(memory.appCPU.samples[group.id] ?? [], interval: memory.interval)
                                            .frame(width: 105, height: 23)
                                    } else {
                                        Meter(fraction: Double(group.bytes) / Double(max(memory.groups.first?.bytes ?? 0, 1)), color: Ink.colors[0])
                                            .frame(width: 105)
                                    }
                                    Text(memoryText(group.bytes)).font(.headline.monospacedDigit()).frame(width: 88, alignment: .trailing)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }.padding(.horizontal, 16).padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(group.app.name + " 메모리와 디스크 사용량 보기")
                        }
                    }.panelStyle()
                }
            }.padding(26)
        }
        .onAppear {
            memory.display(.mac, visible: true)
            model.refreshCapacityIfStale()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            if memory.showingMac { model.refreshCapacityIfStale() }
        }
        .onDisappear { memory.display(.mac, visible: false) }
    }

    private func tile(_ page: Page, value: String, suffix: String, fraction: Double?, color: Color,
                      caption: String, measuredAt: Date? = nil) -> some View {
        Button { model.switchPage(page) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(page.rawValue, systemImage: page.symbol).font(.headline)
                    Spacer()
                    if let measuredAt {
                        Text(measuredAt.formatted(.dateTime.hour().minute()) + " 측정")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).help(dayTime(measuredAt))
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).tracking(-0.8)
                    Text(suffix).font(.caption).foregroundStyle(.secondary)
                }
                Meter(fraction: fraction, color: color)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).panelStyle().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Meter: View {
    let fraction: Double?
    let color: Color
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.primary.opacity(0.09)).overlay(alignment: .leading) {
                if let fraction { Capsule().fill(color).frame(width: geo.size.width * max(0, min(fraction, 1))) }
            }
        }.frame(height: 7).accessibilityHidden(true)
    }
}

private struct CPUOverview: View {
    let cpu: CPULoad?
    let measuredAt: Date?
    let description: String
    private var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "정상"
        case .fair: return "약간 높음"
        case .serious: return "높음"
        case .critical: return "위험"
        @unknown default: return "확인 불가"
        }
    }
    private var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        if minutes >= 1440 { return "\(minutes / 1440)일 \(minutes % 1440 / 60)시간" }
        return "\(minutes / 60)시간 \(minutes % 60)분"
    }
    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("CPU 사용률", systemImage: "cpu").font(.headline)
                    Spacer()
                    if let measuredAt {
                        Text(measuredAt.formatted(.dateTime.hour().minute().second())).font(.caption.monospacedDigit())
                    }
                }
                Text(cpuPercent(cpu?.busy)).font(.system(size: 42, weight: .semibold, design: .rounded)).tracking(-1)
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        if let cpu {
                            Rectangle().fill(Ink.accent).frame(width: geo.size.width * cpu.user)
                            Rectangle().fill(Ink.colors[1]).frame(width: geo.size.width * cpu.system)
                        }
                    }
                }.frame(height: 7).background(.primary.opacity(0.1)).clipShape(Capsule())
                HStack(spacing: 6) {
                    Circle().fill(Ink.accent).frame(width: 7)
                    Text("사용자 " + cpuPercent(cpu?.user))
                    Spacer()
                    Circle().fill(Ink.colors[1]).frame(width: 7)
                    Text("시스템 " + cpuPercent(cpu?.system))
                }.font(.caption.monospacedDigit())
            }.frame(minWidth: 190, maxWidth: .infinity)
            VStack(spacing: 4) {
                HouseArt().frame(maxWidth: .infinity, maxHeight: 104)
                Text(description).font(.caption).lineLimit(1).minimumScaleFactor(0.75).help(description)
            }
            VStack(spacing: 14) {
                LabeledContent("논리 코어", value: "\(ProcessInfo.processInfo.processorCount)개")
                LabeledContent("발열 상태", value: thermal)
                LabeledContent("활성 시간", value: uptime).help("시동 후 잠자기를 제외한 시간")
            }.frame(width: 177).font(.system(size: 13, weight: .medium))
        }.padding(.horizontal, 22).padding(.vertical, 13).frame(height: 154).foregroundStyle(Ink.heroText)
            .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16))
    }
}
