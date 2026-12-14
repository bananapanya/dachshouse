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
    private var warning: String? {
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical { return "발열 상태 " + thermal.label }
        if let pressure = memory.reading?.pressure, pressure == .warning || pressure == .critical {
            return "메모리 압력 " + pressure.label
        }
        if DachsMood.lowSpace(model.disk) { return "여유 공간 5% 미만" }
        if DachsMood.lowBattery(battery.reading), let level = battery.reading?.level {
            return "배터리 \(level)% 남음"
        }
        if memory.diagnostics.load.sustained { return "CPU 사용률 85% 이상 · 1분 이상 지속" }
        return nil
    }
    private var description: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return [CPULoad.chip, memoryText(Int64(ProcessInfo.processInfo.physicalMemory)) + " 메모리",
                "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"]
            .compactMap { $0 }.joined(separator: "   ·   ")
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageTitle(title: Page.mac.rawValue, subtitle: description)
                    Spacer()
                    Button { editingMenu.toggle() } label: { Label("메뉴 막대", systemImage: "menubar.rectangle") }
                        .buttonStyle(ActionStyle())
                        .popover(isPresented: $editingMenu) {
                            MenuBarControls(model: model).environmentObject(memory).environmentObject(battery).environmentObject(network)
                                .padding(16).frame(width: 406).background(Ink.paper)
                        }
                    Button { model.switchPage(.diagnosis) } label: { Label("Mac 진단", systemImage: "stethoscope") }
                        .buttonStyle(ActionStyle())
                    RefreshButton(busy: memory.refreshing) {
                        model.refreshCapacity()
                        memory.refresh()
                        battery.refresh()
                    }
                }
                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(Ink.clay)
                }
                CPUOverview(model: model)
                HStack(spacing: 13) {
                    let sample = memory.reading
                    tile(.memory, value: memoryText(sample?.used), suffix: "사용 중",
                         fraction: sample.map { Double($0.used) / Double($0.total) }, color: Ink.colors[0],
                         caption: sample.map { "압력 \($0.pressure.label)  ·  \(memoryText($0.available)) 사용 가능" } ?? (memory.refreshing ? "측정 중…" : "메모리 확인 불가"),
                         measuredAt: sample?.date)
                    let disk = model.disk
                    tile(.overview, value: disk.map { diskText($0.free) } ?? "—", suffix: "여유",
                         fraction: disk.map { Double($0.free) / Double($0.total) }, color: Ink.colors[2],
                         caption: disk.map { "전체 \(diskText($0.total))  ·  \(diskText(max(0, $0.total - $0.free))) 사용 중" } ?? "용량 확인 불가",
                         measuredAt: disk?.date)
                    if battery.hasBattery && battery.reading == nil {
                        tile(.battery, value: "—", suffix: "잔량", fraction: nil, color: Ink.colors[1],
                             caption: battery.refreshing ? "측정 중…" : "배터리 확인 불가")
                    } else if let reading = battery.reading {
                        tile(.battery, value: reading.levelText, suffix: "잔량",
                             fraction: reading.level.map { Double($0) / 100 }, color: Ink.colors[1],
                             caption: reading.estimate ?? reading.state.rawValue, measuredAt: reading.date)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("사용량 상위 앱").font(.system(size: 17, weight: .semibold))
                        Picker("앱 정렬", selection: $byCPU) {
                            Text("메모리순").tag(false)
                            Text("CPU순").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 146)
                        Spacer()
                        Button { model.switchPage(.memory) } label: { Label("전체 앱 보기", systemImage: "arrow.right") }
                            .buttonStyle(.plain).foregroundStyle(Ink.accent).font(.callout.weight(.medium))
                    }
                    VStack(spacing: 0) {
                        let apps = leaders
                        if !apps.isEmpty {
                            HStack(spacing: 12) {
                                Text("앱")
                                Spacer()
                                Text("CPU").frame(width: 78, alignment: .trailing)
                                    .help("코어 1개 기준 100%, 하위 프로세스 포함")
                                Text("메모리 변화").frame(width: 96, alignment: .trailing)
                                Text(byCPU ? "CPU 추이" : "상대 사용량").frame(width: 105)
                                Text("메모리").frame(width: 88, alignment: .trailing)
                                Color.clear.frame(width: 10, height: 1)
                            }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 16).frame(height: 29)
                            Divider()
                        } else if byCPU && !memory.groups.isEmpty {
                            Text("앱별 CPU 사용률 측정 중…").foregroundStyle(.secondary).padding(20)
                        } else if memory.groups.isEmpty {
                            Text(memory.refreshing ? "앱 확인 중…" : "앱 사용량 확인 불가")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(20)
                        }
                        ForEach(apps) { group in
                            if group.id != apps.first?.id { Divider().padding(.leading, 50) }
                            Button { model.appFocus = AppFocus(group) } label: {
                                HStack(spacing: 12) {
                                    AppLogo(url: group.app.url, size: 26)
                                    Text(group.app.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(cpuPercent(memory.appCPU.current[group.id]))
                                        .font(.callout.monospacedDigit()).frame(width: 78, alignment: .trailing)
                                        .help("코어 1개 기준 100%, 하위 프로세스 포함")
                                    if let change = memory.baseline?.change(for: group) {
                                        Text(memoryChangeText(change.bytes)).font(.caption.monospacedDigit())
                                            .foregroundStyle(change.bytes > 0 ? Ink.clay : .secondary)
                                            .frame(width: 96, alignment: .trailing).help(dayTime(change.date) + " 기준")
                                    } else {
                                        Text("—").frame(width: 96, alignment: .trailing)
                                    }
                                    if byCPU {
                                        TrendLine.cpu(memory.appCPU.samples[group.id] ?? [], interval: memory.interval)
                                            .frame(width: 105, height: 23)
                                    } else {
                                        Meter(fraction: Double(group.bytes) / Double(max(memory.groups.first?.bytes ?? 0, 1)), color: Ink.colors[0])
                                            .frame(width: 105).help("메모리를 가장 많이 쓰는 앱과 비교")
                                    }
                                    Text(memoryText(group.bytes)).font(.headline.monospacedDigit()).frame(width: 88, alignment: .trailing)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).frame(width: 10)
                                }.padding(.horizontal, 16).padding(.vertical, 7).contentShape(Rectangle())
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
            VStack(alignment: .leading, spacing: 8) {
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
                .padding(14).panelStyle().contentShape(Rectangle())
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
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    private var cpu: CPULoad? { memory.cpu }
    private var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        if minutes >= 1440 { return "\(minutes / 1440)일 \(minutes % 1440 / 60)시간" }
        return "\(minutes / 60)시간 \(minutes % 60)분"
    }
    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("CPU 사용률", systemImage: "cpu").font(.headline)
                    Spacer()
                    if let measuredAt = memory.cpuDate {
                        Text(measuredAt.formatted(.dateTime.hour().minute().second())).font(.caption.monospacedDigit())
                    }
                }
                Text(cpuPercent(cpu?.busy)).font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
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
            let recent = memory.cpuHistory.filter { point in
                (memory.cpuDate ?? Date()).timeIntervalSince(point.date) <= 120
            }
            if recent.count > 1, let start = recent.first, let end = recent.last {
                VStack(spacing: 6) {
                    TrendLine(points: recent, color: Ink.accent, duration: 120, gap: Double(memory.interval) * 2.5)
                        .frame(height: 65)
                    HStack {
                        Text(start.date.formatted(.dateTime.hour().minute().second()))
                        Spacer()
                        Text(end.date.formatted(.dateTime.hour().minute().second()))
                    }.font(.caption.monospacedDigit())
                }.frame(maxWidth: .infinity)
            }
            DachsHeaderButton(model: model, size: 74).frame(width: 122)
            VStack(spacing: 13) {
                LabeledContent("논리 코어", value: "\(ProcessInfo.processInfo.processorCount)개")
                LabeledContent("발열 상태", value: ProcessInfo.processInfo.thermalState.label)
                LabeledContent("활성 시간", value: uptime).help("시동 후 잠자기를 제외한 시간")
            }.frame(width: 154).font(.callout.monospacedDigit())
        }.padding(.horizontal, 19).padding(.vertical, 12).frame(height: 134).foregroundStyle(Ink.heroText)
            .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 11))
    }
}
