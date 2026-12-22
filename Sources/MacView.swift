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
    @HouseState private var viewport: CGFloat = 0
    @HouseState private var upper: CGFloat = 0
    // Fill the space left under the summary instead of a fixed four rows.
    private var rowCount: Int {
        guard viewport > 0, upper > 0 else { return 6 }
        return min(15, max(4, Int((viewport - upper - 52 - 16 - 30) / 41)))
    }
    private var leaders: [MemoryGroup] {
        if !byCPU { return Array(memory.groups.prefix(rowCount)) }
        let usage = memory.appCPU.current
        return Array(memory.groups.filter { usage[$0.id] != nil }.sorted {
            (usage[$0.id] ?? 0) > (usage[$1.id] ?? 0)
        }.prefix(rowCount))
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
                HardwareStrip(reading: memory.hardware)
                HStack(spacing: 13) {
                    let sample = memory.reading
                    let used = memory.history.points(seconds: 3600, now: sample?.date ?? Date()).map { ($0.date, Double($0.used)) }
                    tile(.memory, value: memoryText(sample?.used), suffix: "사용 중",
                         fraction: sample.map { Double($0.used) / Double($0.total) }, color: Ink.memory,
                         caption: sample.map { "압력 \($0.pressure.label)  ·  \(memoryText($0.available)) 사용 가능" } ?? (memory.refreshing ? "측정 중…" : "메모리 확인 불가"),
                         measuredAt: sample?.date, trend: used,
                         change: change(used) { memoryChangeText(Int64($0)) }, warnsWhenUp: true)
                    let disk = model.disk
                    let free = model.history.points.filter { (disk?.date ?? Date()).timeIntervalSince($0.date) <= 86400 }
                        .map { ($0.date, Double($0.free)) }
                    tile(.overview, value: disk.map { diskText($0.free) } ?? "—", suffix: "여유",
                         fraction: disk.map { Double($0.free) / Double($0.total) }, color: Ink.disk,
                         caption: disk.map { "전체 \(diskText($0.total))  ·  \(diskText(max(0, $0.total - $0.free))) 사용 중" } ?? "용량 확인 불가",
                         measuredAt: disk?.date, trend: free,
                         change: change(free) { changeText(Int64($0)) }, warnsWhenUp: false)
                    if battery.hasBattery && battery.reading == nil {
                        tile(.battery, value: "—", suffix: "잔량", fraction: nil, color: Ink.battery,
                             caption: battery.refreshing ? "측정 중…" : "배터리 확인 불가")
                    } else if let reading = battery.reading {
                        let levels = battery.points.filter { reading.date.timeIntervalSince($0.date) <= 21600 }
                            .map { ($0.date, Double($0.level)) }
                        tile(.battery, value: reading.levelText, suffix: "잔량",
                             fraction: reading.level.map { Double($0) / 100 },
                             color: (reading.level ?? 100) <= 20 ? Ink.clay : Ink.battery,
                             caption: reading.estimate ?? reading.state.rawValue, measuredAt: reading.date,
                             trend: levels, range: 0...100,
                             change: change(levels) { $0 == 0 ? "변화 없음" : ($0 > 0 ? "+" : "−") + "\(Int(abs($0)))%p" }, warnsWhenUp: nil)
                    }
                }
              }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { upper = $0 }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        SectionTitle(title: "사용량 상위 앱")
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
                                        Meter(fraction: Double(group.bytes) / Double(max(memory.groups.first?.bytes ?? 0, 1)), color: Ink.memory)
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
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
        .onAppear {
            memory.display(.mac, visible: true)
            model.refreshCapacityIfStale()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            if memory.showingMac { model.refreshCapacityIfStale() }
        }
        .onDisappear { memory.display(.mac, visible: false) }
    }

    private func change(_ points: [(Date, Double)], _ text: (Double) -> String) -> (String, Bool?)? {
        // A few seconds of readings would show noise as a trend.
        guard points.count > 1, let first = points.first, let last = points.last,
              last.0.timeIntervalSince(first.0) >= 60 else { return nil }
        let delta = last.1 - first.1
        return (text(delta), delta == 0 ? nil : delta > 0)
    }
    /// The time these points cover. Until enough is recorded, that is less than a card can show.
    static func span(_ points: [(Date, Double)]) -> String {
        guard let first = points.first, let last = points.last else { return "" }
        let minutes = last.0.timeIntervalSince(first.0) / 60
        return minutes < 55 ? "\(max(1, Int(minutes)))분" : "\(Int((minutes / 60).rounded()))시간"
    }
    private func tile(_ page: Page, value: String, suffix: String, fraction: Double?, color: Color,
                      caption: String, measuredAt: Date? = nil, trend: [(Date, Double)] = [],
                      range: ClosedRange<Double>? = nil, change: (String, Bool?)? = nil, warnsWhenUp: Bool? = true) -> some View {
        let period = Self.span(trend)
        return Button { model.switchPage(page) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(page.rawValue).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        BigValue(value: value, suffix: suffix)
                        if let change {
                            ChangeBadge(text: period + " " + change.0, rising: change.1, warnsWhenUp: warnsWhenUp)
                        } else {
                            Text(" ").font(.caption2).accessibilityHidden(true) // Holds the line until there is a change to show.
                        }
                    }.layoutPriority(1)
                    Spacer(minLength: 4)
                    if change != nil {
                        Sparkline(points: trend, color: color, range: range).frame(minWidth: 36, maxWidth: 92).frame(height: 36)
                            .help("최근 \(period) 추이")
                    }
                }
                Meter(fraction: fraction, color: color)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle().contentShape(Rectangle())
        }.buttonStyle(.plain).help(measuredAt.map { dayTime($0) + " 측정" } ?? page.rawValue)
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
    private func ago(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(Int(seconds))초 전" : "\(Int((seconds / 60).rounded()))분 전"
    }
    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("CPU 사용률").font(.headline)
                    Spacer()
                    if let measuredAt = memory.cpuDate {
                        Text(measuredAt.formatted(.dateTime.hour().minute().second())).font(.caption.monospacedDigit())
                    }
                }
                BigValue(value: cpuPercent(cpu?.busy), size: 36)
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        if let cpu {
                            Rectangle().fill(Ink.cpu).frame(width: geo.size.width * cpu.user)
                            Rectangle().fill(Ink.battery).frame(width: geo.size.width * cpu.system)
                        }
                    }
                }.frame(height: 7).background(.primary.opacity(0.1)).clipShape(Capsule())
                HStack(spacing: 6) {
                    Circle().fill(Ink.cpu).frame(width: 7, height: 7)
                    Text("사용자 " + cpuPercent(cpu?.user))
                    Spacer()
                    Circle().fill(Ink.battery).frame(width: 7, height: 7)
                    Text("시스템 " + cpuPercent(cpu?.system))
                }.font(.caption.monospacedDigit())
            }.frame(minWidth: 190, maxWidth: .infinity)
            let recent = memory.cpuHistory.filter { point in
                (memory.cpuDate ?? Date()).timeIntervalSince(point.date) <= 120
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("최근 2분").font(.caption.weight(.semibold)).fixedSize()
                    Spacer()
                    if recent.count > 1 {
                        let values = recent.map(\.busy)
                        let average = "평균 " + cpuPercent(values.reduce(0, +) / Double(values.count))
                        ViewThatFits(in: .horizontal) {
                            Text("최고 " + cpuPercent(values.max()) + "  ·  " + average).lineLimit(1)
                            Text(average).lineLimit(1)
                        }.font(.caption2.monospacedDigit()).opacity(0.8)
                    }
                }
                HStack(spacing: 5) {
                    VStack(alignment: .trailing) { Text("100%"); Spacer(); Text("50%"); Spacer(); Text("0%") }
                        .font(.system(size: 9).monospacedDigit()).opacity(0.7).frame(width: 27)
                    if recent.count > 1 {
                        TrendLine(points: recent, color: Ink.cpu, duration: 120, gap: Double(memory.interval) * 2.5, guides: true)
                    } else {
                        Text("측정 중…").font(.caption).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                if let start = recent.first, let end = recent.last, recent.count > 1 {
                    HStack {
                        Text(ago(end.date.timeIntervalSince(start.date)))
                        Spacer()
                        Text("지금")
                    }.font(.system(size: 9).monospacedDigit()).opacity(0.7).padding(.leading, 32)
                }
            }.frame(maxWidth: .infinity).help("전체 CPU 사용률 · 이 화면이 보이는 동안 측정한 값")
            DachsHeaderButton(model: model, size: 74).frame(width: 122)
            VStack(spacing: 11) {
                FactRow(title: "논리 코어", value: "\(ProcessInfo.processInfo.processorCount)개")
                FactRow(title: "발열", value: ProcessInfo.processInfo.thermalState.label)
                FactRow(title: "켜진 시간", value: uptime).help("시동 후 잠자기를 제외한 시간")
            }.frame(width: 148)
        }.heroStyle(height: 150)
    }
}
