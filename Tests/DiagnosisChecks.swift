import AppKit

@MainActor func checkDiagnostics() async throws {
    #if HOUSE_TESTS
    try checkWidgetData()
    #endif
    let id = "DachsHouse.DiagnosticChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let house = HouseModel(preferences: prefs)
    let monitor = MemoryMonitor(preferences: prefs)
    let network = NetworkMonitor(preferences: prefs)
    let now = Date()
    func time(_ seconds: Int) -> Date { now.addingTimeInterval(Double(seconds)) }
    func point(_ seconds: Int, _ pressure: MemoryPressure = .normal, swap: UInt64 = 0) -> MemoryPoint {
        var value = xsw_usage()
        value.xsu_used = swap
        return MemoryPoint(MemoryReading(date: time(seconds), total: 8 << 30, pageSize: 4096,
                                         vm: vm_statistics64(), swap: value, pressure: pressure)!)
    }
    func group(_ bytes: Int64, start: UInt64 = 1) -> MemoryGroup {
        let app = MemoryApp(pid: 40, name: "Sample", bundle: "example.sample", url: URL(fileURLWithPath: "/Sample.app"),
                            launched: now, hidden: false)
        let row = MemoryProcess(id: .init(pid: 40, start: start), parent: 1, name: app.name,
                                bytes: bytes, peak: bytes, resident: bytes)
        return MemoryGroup(app: app, root: row, members: [row], bytes: bytes)
    }
    let sample = group(100 << 20)
    var log = Diagnostics()
    try expect(!log.shouldCapture(point(0)) && log.shouldCapture(point(1, .warning)), "Capture elevated pressure only")
    _ = log.observe(point(1, .warning), groups: [sample], allApps: false, cpu: [:], busy: nil)
    try expect(log.events.first?.apps.first?.bytes == sample.bytes && log.traces.isEmpty &&
               !log.shouldCapture(point(2, .warning)) && log.shouldCapture(point(3, .critical)),
               "One pressure capture, allow escalation")
    _ = log.observe(point(5), groups: nil, allApps: false, cpu: [:], busy: nil)
    try expect(!log.shouldCapture(point(6, .warning)), "Coalesce warning oscillation")
    for i in 0...4 {
        _ = log.observe(point(10 + i * 15, swap: 700 << 20), groups: [sample], allApps: true,
                        cpu: [sample.id: 1.2], busy: 0.87)
        try expect(log.load.sustained == (i == 4), "Wait for a full minute of elevated CPU")
    }
    try expect(log.events.count == 4 && log.events[0].title.contains("Sample") && log.events[1].title.contains("전체 CPU") &&
               log.events[2].title.contains("스왑"), "Capture swap, single-app and system CPU once")
    log.interrupt()
    try expect(!log.load.sustained, "Sleep interrupts continuous load")
    log.clear()
    for i in 0...5 {
        _ = log.observe(point(75 + i * 8), groups: [sample], allApps: true, cpu: [sample.id: 1.1], busy: 0.18)
    }
    log.pauseApps()
    for i in 0...4 {
        _ = log.observe(point(120 + i * 15), groups: [sample], allApps: true, cpu: [sample.id: 1.2], busy: 0.12)
        try expect(log.events.count == (i == 4 ? 1 : 0), "Restart app streak after hiding, even when the system is idle")
    }
    log.start()
    for i in 0...15 {
        let app = group(sample.bytes + Int64(i) * 1024)
        _ = log.observe(point(190 + i * 2), groups: [app], allApps: true,
                        cpu: [app.id: i == 3 ? 1.7 : 0.2], busy: 0.25)
        try expect((log.run != nil) == (i < 15), "Complete a manual run after 30 seconds")
    }
    try expect(log.events.first?.apps.first?.change == 15 * 1024 && log.events.first?.apps.first?.cpu == 1.7,
               "Report matching launch growth and peak CPU")
    log = Diagnostics()
    log.toggle(sample, date: now)
    var spikes = AppTrace(sample, at: now)
    var names = [String]()
    for i in 0...25 {
        let app = group(sample.bytes + Int64(i) * (21 << 20))
        names += log.observe(point(i * 60), groups: [app], allApps: false, cpu: [:], busy: nil)
        spikes.record(bytes: i < 3 ? sample.bytes : 800 << 20, date: time(i * 60), tracked: true)
    }
    try expect(log.rising.count == 1 && names == ["Sample"] && !spikes.rising,
               "Flag a sustained rise once, not a jump followed by a plateau")
    _ = log.observe(point(2200), groups: [sample], allApps: false, cpu: [:], busy: nil)
    try expect(log.rising.isEmpty, "Do not carry growth over an unobserved interval")
    _ = log.observe(point(2300), groups: [group(200, start: 2)], allApps: false, cpu: [:], busy: nil)
    try expect(log.tracked.isEmpty && log.watching.isEmpty, "Never transfer tracking to a reused PID")
    await monitor.enableGrowthAlerts(true, authorize: { false })
    try expect(!monitor.growthAlerts && monitor.alertError != nil, "No alerts after permission denial")
    monitor.track(sample)
    try expect(monitor.cadence == 60 && monitor.needsProcesses, "Explicit background tracking")
    monitor.untrack(sample.id)
    monitor.startDiagnosis()
    try expect(monitor.cadence == 2 && monitor.needsProcesses, "Manual scan requests process samples")
    monitor.cancelDiagnosis()
    try expect(monitor.cadence == 300 && !monitor.needsProcesses, "Restore background policy after cancel")
    monitor.display(.widget, visible: true)
    network.display(.widget, visible: true)
    try expect(monitor.cadence == 5 && monitor.needsCPU && !monitor.needsProcesses && network.cadence == 5,
               "Widget never triggers process walks")
    monitor.interval = 2
    monitor.setWindowVisible(true)
    try expect(monitor.cadence == 5 && !monitor.needsProcesses, "An unrelated window does not speed up widget polling")
    monitor.display(.mac, visible: true)
    try expect(monitor.cadence == 2 && monitor.needsProcesses, "A visible Mac page still uses its configured interval")
    monitor.display(.mac, visible: false)
    monitor.setWindowVisible(false)
    monitor.display(.widget, visible: false)
    network.display(.widget, visible: false)
    try expect(network.cadence == nil && monitor.cadence == 300, "Covered widget returns to idle")
    monitor.display(.widgetPreview, visible: true)
    try expect(monitor.cadence == 5 && monitor.needsCPU && !monitor.needsProcesses, "The editor preview reads CPU like a desktop widget")
    monitor.display(.widgetPreview, visible: false)
    try expect(monitor.cadence == 300 && !monitor.needsCPU, "Closing the editor returns to idle")
    try expect(!house.widget.enabled, "No widget on first launch")
    house.widget = WidgetOptions(enabled: true, floating: true, compact: true, content: .network, skin: .moon, fixedPose: .dig)
    house.menuOptions[.dashboard] = .mood
    let next = HouseModel(preferences: prefs)
    try expect(house.widget == next.widget && next.menuOptions[.dashboard] == .mood &&
               !MenuMetric.cpu.glyphs.contains(.mood), "Persist skin and keep the status icon dashboard-only")
    let old = Data(#"{"enabled":true,"floating":true,"compact":true,"content":"network","skin":"moon","fixedPose":"dig"}"#.utf8)
    let legacy = try JSONDecoder().decode(WidgetOptions.self, from: old)
    try expect(legacy == house.widget && legacy.design == .classic && legacy.age == nil &&
               next.menuOptions.age == .adult && next.menuOptions.header == .house,
               "Existing panels follow the original adult without losing their skin, content or pose")
    house.menuOptions.age = .senior
    house.menuOptions.header = .runner
    house.menuOptions[.cpu] = .sprint
    house.widget.age = .puppy
    house.widget.design = .strip
    let styled = HouseModel(preferences: prefs)
    try expect(styled.widget == house.widget && styled.widget.height == 72 && styled.widget.width == 176 &&
               styled.menuOptions.age == .senior && styled.menuOptions.header == .runner &&
               styled.menuOptions[.cpu] == .sprint && styled.menuOptions[.dashboard] == .mood,
               "The widget age override, header and individual outputs survive relaunch")
    styled.widget.age = nil
    styled.widget.compact = false
    for design in WidgetLayout.allCases {
        styled.widget.design = design
        let restored = HouseModel(preferences: prefs)
        try expect(restored.widget.design == design && restored.widget.age == nil && restored.widget.width == 352 &&
                   restored.widget.height == (design == .strip ? 72 : 176) && restored.widget.fixedPose == .dig,
                   "Switching layouts keeps the saved pose and restores the correct panel size")
    }
    try expect(MenuMetric.allCases.allSatisfy { $0.glyphs.filter(\.runs) == [.runner, .sprint] },
               "Every menu item supports both runner styles")
    #if HOUSE_TESTS
    try checkDachsMotion()
    try checkMenuRunner()
    try expect(DachsStride.fps(nil) == 12 && DachsStride.fps(.nan) == 12 &&
               DachsStride.fps(-1) == 12 && DachsStride.fps(2) == 24 &&
               DachsStride.fps(0.2) < DachsStride.fps(0.8) &&
               DachsStride.cyclesPerSecond(DachsStride.fps(0.5)) == 1.5,
               "Menu and widget share one to two strides per second as CPU load rises")
    for age in DachsAge.allCases {
        for color in [false, true] {
            let frames = (0..<DachsStride.frames).map { DachsRunner.image(age: age, color: color, frame: $0) }
            try expect(frames.allSatisfy { $0.size == NSSize(width: 32, height: 18) && $0.isTemplate == !color } &&
                       frames[0] === DachsRunner.image(age: age, color: color, frame: 0),
                       "Running icons reuse fixed-size frames without shifting adjacent menu items")
        }
    }
    #endif
    let low = BatteryReading(source: ["Type":"InternalBattery", "Max Capacity":100, "Current Capacity":6, "Power Source State":"Battery Power"])
    let charging = BatteryReading(source: ["Type":"InternalBattery", "Power Source State":"AC Power", "Is Charging":true])
    let full = VolumePoint(date: now, total: 1000, free: 20)
    try expect(DachsMood.resolve(pressure: .warning, busy: true, disk: full, battery: low) == .pressure &&
               DachsMood.resolve(pressure: .normal, busy: true, disk: full, battery: low) == .low &&
               DachsMood.resolve(pressure: .normal, busy: true, disk: full, battery: nil) == .space &&
               DachsMood.resolve(pressure: .normal, busy: true, disk: nil, battery: charging) == .busy &&
               DachsMood.resolve(pressure: .normal, busy: false, disk: nil, battery: charging) == .charging &&
               DachsMood.resolve(pressure: nil, busy: false, disk: nil, battery: nil) == .waiting,
               "Use consistent priority across the menu and widget")
}

func checkSpaceHistory() throws {
    let calendar = Calendar.current
    let now = calendar.startOfDay(for: Date()).addingTimeInterval(3600 * 12)
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }
    func snapshot(_ days: Int, _ bytes: Int64, _ partial: Bool = false) throws -> FolderSnapshot {
        let data = try JSONSerialization.data(withJSONObject: ["bytes": bytes, "partial": partial] as [String: Any])
        let usage = try JSONDecoder().decode(Usage.self, from: data)
        return FolderSnapshot(date: day(days), rows: [FolderEntry(path: "/Demo/App", directory: true, usage: usage)])
    }
    var folder = Watched(path: "/Demo")
    for offset in [-39, -30, -7, -1, 0] { folder.record(try snapshot(offset, Int64(40 + offset) * 100_000_000)) }
    func report(_ period: SpacePeriod) -> FolderComparison {
        FolderComparison(folder, period: period, failed: false, now: now)
    }
    try expect(report(.month).change == 3_000_000_000 && report(.week).change == 700_000_000 &&
               report(.yesterday).change == 100_000_000 && report(.month).rapid && !report(.week).rapid,
               "Compare the selected date and distinguish rapid growth")
    try expect(folder.daily?.count == 4, "Bound long-term folder totals")
    let old = try JSONDecoder().decode(Watched.self, from: Data(#"{"path":"/Demo"}"#.utf8))
    try expect(old.daily == nil, "Read existing watched folder records")
    folder.record(try snapshot(0, 8, true))
    try expect(report(.previous).change == nil && report(.month).change == nil, "Do not compare partial totals")
    let disk = VolumePoint(date: now, total: 100, free: 20)
    let prior = VolumePoint(date: day(-30), total: 100, free: 60)
    var history = DiskHistory()
    history.sample(prior)
    history.sample(disk)
    try expect(SpacePeriod.month.volume(history.points, latest: disk)?.free == 60 &&
               SpacePeriod.week.volume(history.points, latest: disk) == nil &&
               SpacePeriod.month.volume([prior], latest: .init(date: now, total: 200, free: 60)) == nil,
               "Retain 30-day capacity without inventing dates or comparing resized volumes")
}
