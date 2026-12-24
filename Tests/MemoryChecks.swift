import Combine
import Foundation

@MainActor func checkMemory() async throws {
    let domain = "DachsHouse.MemoryChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { preferences.removePersistentDomain(forName: domain) }
    let house = HouseModel(preferences: preferences)
    try expect(house.page == .mac && !house.page.scans, "Open Mac overview without walking files")
    house.switchPage(.memory)
    try expect(!house.page.scans && !house.loading && !house.inventoryBusy && house.candidates.isEmpty, "Memory does not scan storage")

    let now = Date()
    var vm = vm_statistics64()
    vm.internal_page_count = 50
    vm.purgeable_count = 8
    vm.compressor_page_count = 15
    vm.wire_count = 12
    vm.external_page_count = 15
    vm.free_count = 10
    vm.speculative_count = 2
    vm.swapins = 13
    vm.swapouts = 7
    func sample(_ offset: TimeInterval, _ pressure: MemoryPressure = .normal) -> MemoryReading {
        MemoryReading(date: now.addingTimeInterval(offset), total: 100 * 16384, pageSize: 16384, vm: vm, swap: nil, pressure: pressure)!
    }
    let current = sample(0)
    try expect(current.used == 69 * 16384 && current.percent == 69 && current.app == 42 * 16384, "Exclude purgeable and count compression once")
    try expect(current.cached == 23 * 16384 && current.available == 31 * 16384 && current.free == 8 * 16384, "Cache and speculative memory are not counted twice")
    try expect(current.swapUsed == nil && memoryText(current.swapUsed) == "—" && current.swapIns == 13 && current.swapOuts == 7, "Missing swap data is distinct from zero")
    try expect(MemoryReading(total: 0, pageSize: 4096, vm: vm, swap: nil, pressure: .normal) == nil, "Reject zero physical memory")
    try expect(MemoryReading(total: 4096, pageSize: 4096, vm: vm, swap: nil, pressure: .unknown) == nil, "Reject inconsistent memory samples")
    var swap = xsw_usage()
    swap.xsu_used = 1024
    let intel = MemoryReading(total: 100 * 4096, pageSize: 4096, vm: vm, swap: swap, pressure: .critical)
    try expect(intel?.used == 69 * 4096 && intel?.swapUsed == 1024 && intel?.pressure == .critical, "Respect the host page size and independent pressure")
    try expect(MemoryMenuValue.percent.text(intel) == "69%" && MemoryMenuValue.pressure.text(intel) == "위험", "Menu values")
    let ticks = CPUTicks(user: .max - 1, system: 123, idle: 234, nice: 91)
    try expect(ticks.load(since: ticks) == nil, "Ignore empty CPU intervals")
    let cpu = CPUTicks(user: 0, system: 124, idle: 240, nice: 92).load(since: ticks)
    try expect(cpu?.user == 0.3 && cpu?.system == 0.1, "CPU load accounts for wrapping counters and nice ticks")

    var burst = MemoryHistory()
    for point in [sample(0), sample(10, .critical), sample(20), sample(300)] {
        _ = burst.record(MemoryPoint(point))
    }
    let restoredBurst = MemoryHistory(saved: burst.day, now: now.addingTimeInterval(300))
    for period in [3600.0, 86400.0] {
        let points = restoredBurst.points(seconds: period, now: now.addingTimeInterval(301))
        try expect(points.map(\.pressure) == [.normal, .critical, .normal, .normal], "Keep a short pressure spike and recovery across relaunch")
        try expect(String(decoding: MemoryHistory.csv(points), as: UTF8.self).contains(",위험\r\n"), "Export short pressure events")
    }
    var dense = MemoryHistory()
    for n in 0...1200 {
        _ = dense.record(MemoryPoint(sample(Double(n * 3), n % 2 == 0 ? .normal : .critical)))
    }
    try expect(dense.day.count <= 1200 && dense.day.first?.date == now && dense.day.last?.pressure == .normal &&
               dense.day.contains { $0.pressure == .critical }, "Compaction retains coverage, peaks and recovery")

    var history = MemoryHistory(saved: [-90000, -3601, -600, 10].map { MemoryPoint(sample(Double($0))) }, now: now)
    try expect(history.day.count == 2, "Only recover the past 24 hours")
    try expect(history.record(MemoryPoint(sample(-300))), "Persist every five minutes")
    try expect(!history.record(MemoryPoint(sample(-299))), "Do not persist each poll")
    try expect(history.record(MemoryPoint(sample(-200, .warning))), "Retain a pressure transition")
    _ = history.record(MemoryPoint(sample(0, .warning)))
    try expect(history.points(seconds: 300, now: now).count == 4, "Use frequent in-memory samples for the last five minutes")
    try expect(history.points(seconds: 3600, now: now).count == 5, "Merge recovered and live samples without overlap")
    try expect(history.points(seconds: 86400, now: now).last?.date == now, "Include current reading between persistent samples")
    let data = try JSONEncoder().encode(history.day)
    preferences.set(data, forKey: "memoryDay")
    try expect(!String(decoding: data, as: UTF8.self).contains("pid"), "No per-process history on disk")
    let report = String(decoding: MemoryHistory.csv([MemoryPoint(current)]), as: UTF8.self)
    try expect(report.contains("\(current.date.formatted(.iso8601)),\(current.used),\(current.compressed),,정상\r\n"), "CSV preserves units and leaves unavailable swap blank")
    _ = history.record(MemoryPoint(sample(86401)))
    try expect(history.day.count == 1 && history.recent.count == 1, "Expire both series")
    _ = history.record(MemoryPoint(sample(0)))
    try expect(history.day.count == 1 && history.day.first?.date == now, "Recover after wall clock changes")

    let monitor = MemoryMonitor(preferences: preferences)
    await monitor.setAlert(.app, level: 4, authorize: { false })
    try expect(monitor.alertError != nil && monitor.alerts.isEmpty, "Do not enable polling when notification permission is denied")
    try expect(monitor.history.day.count == 4 && !monitor.showMenu && monitor.alerts.isEmpty && monitor.cadence == 300, "Opt-in background menu, fast polling and alerts")
    monitor.display(.mac, visible: true)
    try expect(!monitor.needsProcesses && !monitor.needsCPU && monitor.cadence == 300, "A mounted but hidden page is idle")
    monitor.setWindowVisible(true)
    try expect(monitor.needsProcesses && monitor.needsCPU && monitor.cadence == 5, "Visible Mac needs CPU and apps")
    monitor.setWindowVisible(false)
    try expect(!monitor.needsProcesses && !monitor.needsCPU && monitor.cadence == 300, "Minimizing the window stops app and CPU polling")
    monitor.display(.menu, visible: true)
    try expect(monitor.needsProcesses && !monitor.needsCPU && monitor.cadence == 5, "Popup alone needs apps but not CPU")
    monitor.display(.menu, visible: false)
    monitor.setWindowVisible(true)
    try expect(monitor.needsCPU && monitor.needsProcesses, "Restore the Mac page")
    monitor.display(.mac, visible: false)
    monitor.display(.summary, visible: true)
    try expect(!monitor.needsProcesses && !monitor.needsCPU && monitor.cadence == 5, "History and preferences only need aggregate readings")
    monitor.display(.summary, visible: false)
    monitor.display(.memory, visible: true)
    try expect(monitor.needsProcesses && !monitor.needsCPU, "App list never asks for CPU")
    monitor.setWindowVisible(false)
    try expect(!monitor.needsProcesses && monitor.cadence == 300, "Hide the app list")
    monitor.display(.memory, visible: false)
    var menuUpdates = 0
    let subscription = monitor.$showMenu.dropFirst().sink { _ in menuUpdates += 1 }
    monitor.menuInserted = false
    monitor.menuInserted = true
    monitor.menuInserted = true
    try expect(menuUpdates == 1, "Do not republish MenuBarExtra's echo during scene updates")
    try expect(!monitor.needsProcesses && monitor.cadence == 15, "The menu label alone does not scan processes")
    subscription.cancel()
    monitor.interval = 10
    monitor.menuValue = .pressure
    monitor.protect("example.app", name: "Example")
    let restored = MemoryMonitor(preferences: preferences)
    try expect(restored.menuValue == .pressure && restored.interval == 10 && restored.cadence == 15 && restored.protected == ["example.app"], "Restore user choices")
    restored.protect("example.app", name: nil)
    try expect(restored.protected.isEmpty, "Remove protection")
    preferences.set(-1, forKey: "memoryInterval")
    preferences.set(50, forKey: MemoryAlert.percent.key)
    preferences.set(Data("invalid".utf8), forKey: "memoryDay")
    let invalid = MemoryMonitor(preferences: preferences)
    try expect(invalid.interval == 5 && invalid.alerts.isEmpty && invalid.history.day.isEmpty, "Ignore invalid preferences")
    preferences.set(false, forKey: "memoryMenu")
    preferences.set(2, forKey: MemoryAlert.pressure.key)
    let pressureOnly = MemoryMonitor(preferences: preferences)
    try expect(pressureOnly.cadence == 30 && !pressureOnly.needsProcesses, "Pressure alerts do not scan processes")
    preferences.set(4, forKey: MemoryAlert.app.key)
    let appAlerts = MemoryMonitor(preferences: preferences)
    try expect(appAlerts.cadence == 30 && appAlerts.needsProcesses && !appAlerts.needsCPU, "App alerts still monitor while hidden")
    appAlerts.display(.widget, visible: true)
    try expect(appAlerts.cadence == 5 && appAlerts.shouldListApps(at: now, since: nil) &&
               !appAlerts.shouldListApps(at: now.addingTimeInterval(5), since: now) &&
               appAlerts.shouldListApps(at: now.addingTimeInterval(30), since: now),
               "Faster widgets leave background app alerts on their own schedule")
    appAlerts.setWindowVisible(true)
    appAlerts.display(.mac, visible: true)
    appAlerts.interval = 30
    try expect(appAlerts.cadence == 5 && !appAlerts.shouldListApps(at: now.addingTimeInterval(10), since: now) &&
               appAlerts.shouldListApps(at: now.addingTimeInterval(30), since: now),
               "A slow foreground page does not slow down aggregate widget updates or accelerate process walks")
    appAlerts.display(.widget, visible: false)
    try expect(appAlerts.cadence == 30, "Closing the last widget restores the foreground preference")
    appAlerts.statusSampling = true
    try expect(appAlerts.cadence == 15 && !appAlerts.shouldListApps(at: now.addingTimeInterval(15), since: now),
               "The status menu also samples aggregates independently")
    appAlerts.statusSampling = false
    // From here on the monitors read this Mac. An alert it really crosses would go to a notification center this program does not have.
    MemoryAlert.allCases.forEach { preferences.removeObject(forKey: $0.key) }
    let suspended = MemoryMonitor(preferences: preferences)
    suspended.startDiagnosis()
    suspended.startStartup()
    suspended.setSleeping(true)
    suspended.setSleeping(false)
    for _ in 0..<200 where suspended.sampling { try await Task.sleep(for: .milliseconds(10)) }
    try expect(!suspended.sampling && !suspended.refreshing && suspended.reading == nil && suspended.cpu == nil && suspended.history.day.isEmpty &&
               suspended.startup?.interrupted == true && suspended.diagnostics.run == nil,
               "A queued pre-sleep task cannot populate readings or revive an interrupted session on wake")
    // A timer tick is read without showing as a refresh: publishing it drew every observer twice per sample.
    let quiet = MemoryMonitor(preferences: preferences)
    quiet.refresh(forceApps: false)
    try expect(quiet.sampling && quiet.refreshing, "The first reading shows as one that is awaited")
    for _ in 0..<300 where quiet.sampling || quiet.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    try expect(quiet.reading != nil && !quiet.refreshing, "The first reading arrives")
    quiet.refresh(forceApps: false)
    try expect(quiet.sampling && !quiet.refreshing, "A timer tick is read without showing a refresh")
    quiet.refresh()
    try expect(quiet.refreshing, "A refresh asked for during a tick shows at once")
    for _ in 0..<300 where quiet.sampling || quiet.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    try expect(!quiet.sampling && !quiet.refreshing, "It ends when the reading it queued is done")
    quiet.setUnseen("screens", true)
    quiet.showMenu = true
    let hiddenPace = quiet.cadence
    quiet.setUnseen("screens", false)
    try expect(hiddenPace > 15 && quiet.cadence == 15, "The menu bar's pace is dropped while the displays are off")
    quiet.showMenu = false
    var threshold = MemoryThreshold()
    for (value, notify) in [(95, false), (83, false), (90, true), (92, false), (89, false), (90, false), (86, false), (91, true)] {
        try expect(threshold.crossed(value: value, limit: 90, margin: 3) == notify, "Notify on crossing, avoid chatter and startup alerts")
    }

    func app(_ pid: Int32, _ bundle: String = "example.app", time: Date? = nil) -> MemoryApp {
        MemoryApp(pid: pid, name: "Example", bundle: bundle, url: URL(fileURLWithPath: "/Applications/Example.app"),
                  launched: time ?? now, hidden: false)
    }
    func process(_ pid: Int32, _ parent: Int32, _ start: UInt64) -> MemoryProcess {
        MemoryProcess(id: .init(pid: pid, start: start), parent: parent, name: "Helper", bytes: 1024, peak: 4096, resident: 2048)
    }
    let rows = [process(101, 1, 1), process(102, 101, 2), process(103, 102, 3), process(104, 101, 4),
                process(105, 104, 5), process(106, 107, 10), process(107, 106, 10), process(108, 104, 1)]
    let groups = MemoryGroup.group(rows, apps: [app(101), app(104, "example.other"), app(777)])
    try expect(groups.count == 2 && groups[0].bytes == 3072 && groups[1].bytes == 2048, "Count helpers once, stop at nested apps, older children, cycles and missing roots")
    try expect(groups[0].members.count == 3 && groups[0].childNames == ["Helper"], "Name helpers that share a name once")
    let first = groups[0]
    var usage = AppCPU()
    func active(_ ticks: UInt64, start: UInt64 = 1) -> MemoryGroup {
        var root = process(101, 1, start), helper = process(102, 101, 9)
        root.cpuTicks = ticks
        helper.cpuTicks = ticks / 2
        return MemoryGroup(app: app(101), root: root, members: [root, helper], bytes: 2048)
    }
    usage.observe([active(0)], at: now, instant: 1)
    try expect(usage.current.isEmpty, "No CPU rate on first sample")
    usage.observe([active(1_000_000_000)], at: now.addingTimeInterval(1), instant: 1_000_000_001)
    try expect(usage.current[first.id] == 1.5, "A core is 100%, include helper usage")
    usage.observe([active(2_000_000_000, start: 2)], at: now.addingTimeInterval(2), instant: 2_000_000_001)
    try expect(usage.current.isEmpty && usage.samples[first.id] == nil, "Do not transfer CPU history on PID reuse")
    usage.pause()
    usage.observe([active(3_000_000_000, start: 2)], at: now.addingTimeInterval(3), instant: 3_000_000_001)
    try expect(usage.current.isEmpty, "No CPU rate across an idle interval")
    try checkChildCPU(app: app(101), other: app(400, "example.other"), now: now)
    func large(_ mb: Int64, start: UInt64 = 1) -> MemoryGroup {
        let root = process(101, 1, start)
        return MemoryGroup(app: app(101), root: root, members: [root], bytes: mb << 20)
    }
    var alerts = AppMemoryAlerts()
    try expect(alerts.crossings([large(5120)], limit: 4, now: now).isEmpty, "Do not alert for existing apps at launch")
    _ = alerts.crossings([], limit: 4, now: now.addingTimeInterval(30))
    try expect(alerts.crossings([large(5120)], limit: 4, now: now.addingTimeInterval(60)).isEmpty, "A missing app snapshot does not duplicate an alert")
    try expect(alerts.crossings([large(5120)], limit: 4, now: now.addingTimeInterval(3600)).isEmpty, "A long sleep does not re-arm a running app")
    try expect(alerts.crossings([large(5120, start: 2)], limit: 4, now: now.addingTimeInterval(3610)).count == 1, "PID reuse identifies a new launch")
    alerts = AppMemoryAlerts()
    _ = alerts.crossings([], limit: 4, now: now)
    for (mb, count) in [(5120, 1), (6144, 0), (4060, 0), (4096, 0), (3072, 0), (4096, 1)] {
        try expect(alerts.crossings([large(Int64(mb))], limit: 4, now: now).count == count, "New app above threshold alerts once and respects the margin")
    }
    let baseline = MemoryBaseline(date: now, rows: rows, groups: groups)
    var comparison = MemoryBaseline(date: now, rows: rows, groups: [large(512)])
    let next = now.addingTimeInterval(60)
    try expect(comparison.change(for: large(521))?.bytes == 9 << 20 && comparison.change(for: large(512, start: 2)) == nil,
               "Compare a live group only with the same launch")
    comparison.observe([large(380, start: 2)], at: next)
    comparison.observe([large(400, start: 2)], at: next.addingTimeInterval(5))
    let growth = comparison.change(for: large(400, start: 2))
    try expect(growth?.date == next && growth?.bytes == 20 << 20, "A new launch starts at the first observed size")
    try expect(comparison.change(for: large(340, start: 2))?.bytes == -(40 << 20), "Preserve negative changes")
    try expect(baseline.apps[first.id] == 3072 && baseline.processes[first.id] == 1024 && baseline.processes[.init(pid: 101, start: 9)] == nil, "Baselines compare the same process instance and separate group totals")
    try expect(first.matches(app(101), process: first.id, protected: []), "Same app instance can be managed")
    try expect(!first.matches(app(101), process: .init(pid: 101, start: 100), protected: []), "Reject a reused PID")
    try expect(!first.matches(app(101, time: now.addingTimeInterval(1)), process: first.id, protected: []), "Reject a relaunched app")
    try expect(!first.matches(app(101, "example.different"), process: first.id, protected: []), "Reject a different bundle")
    try expect(!first.matches(app(101), process: first.id, protected: ["example.app"]), "Recheck protection before quitting")
    try expect(!app(getpid()).manageable && !app(101, applicationID).manageable && !app(101, "com.apple.finder").manageable, "Self and Finder always protected")
    var sent = [Int32]()
    let quit = MemoryReview(groups: groups, force: false)
    let accepted = quit.request(protected: ["example.app"]) { group, force in sent.append(group.id.pid); return !force }
    try expect(sent == [104] && accepted.count == 1, "Only selected, unprotected apps receive a normal quit request")
    let bulkForce = MemoryReview(groups: groups, force: true)
    try expect(bulkForce.request(protected: []) { _, _ in sent.append(-1); return true }.isEmpty && sent == [104], "Never force quit multiple apps")
    let single = MemoryReview(groups: [first], force: true)
    try expect(single.request(protected: []) { _, force in force }.count == 1, "Single confirmed force quit uses the separate action")
    try expect(single.request(protected: []) { _, _ in false }.isEmpty, "Do not count rejected requests")

    try expect(MemoryReading.read()?.total == Int64(ProcessInfo.processInfo.physicalMemory), "Read the actual Mach counters")
    try expect(MemoryProcess.read(getpid())?.id.pid == getpid(), "Read this process without any privileges")
}

/// Builds run hundreds of short processes. Their time counts once, whether they were seen running or only show up when collected.
func checkChildCPU(app: MemoryApp, other: MemoryApp, now: Date) throws {
    let second: UInt64 = 1_000_000_000
    // Own and collected time in tenths of a second.
    func row(_ pid: Int32, _ parent: Int32, _ start: UInt64, _ own: UInt64, _ children: UInt64 = 0, above: pid_t? = nil) -> MemoryProcess {
        MemoryProcess(id: .init(pid: pid, start: start), parent: parent, name: "p\(pid)", bytes: 1, peak: 1, resident: 1,
                      cpuTicks: own * second / 10, childTicks: children * second / 10, above: above)
    }
    /// Reads once a second and returns the last value, in tenths of a core.
    func measure(_ readings: [[MemoryProcess]], waiting: [Set<pid_t>] = []) -> [Int?] {
        var cpu = AppCPU()
        return readings.enumerated().map { i, rows in
            let groups = MemoryGroup.group(rows, apps: [app, other])
            cpu.observe(groups, at: now.addingTimeInterval(Double(i)), instant: UInt64(i + 1) * second,
                        uncollected: { waiting.indices.contains(i) && waiting[i].contains($0.pid) })
            return groups.first { $0.app == app }.flatMap { cpu.current[$0.id] }.map { Int(($0 * 10).rounded()) }
        }
    }
    try expect(measure([[row(101, 1, 1, 0)], [row(101, 1, 1, 1, 9)], [row(101, 1, 1, 2, 19)]]) == [nil, 10, 11],
               "Count children that start and finish between two readings")
    try expect(measure([[row(101, 1, 1, 0)], [row(101, 1, 1, 0), row(102, 101, second + 5, 8, 1)]]) == [nil, 9],
               "Count a new child from its start")
    try expect(measure([[row(101, 1, 1, 0)], [row(101, 1, 1, 0), row(102, 101, 5, 500)], [row(101, 1, 1, 0), row(102, 101, 5, 507)]]) == [nil, 0, 7],
               "A child that was running before it was listed does not add its past")
    let seen = [row(101, 1, 1, 0), row(102, 101, 2, 500), row(103, 102, 3, 300)]
    try expect(measure([seen, [row(101, 1, 1, 0, 806)], [row(101, 1, 1, 1, 806)]]) == [nil, 6, 1],
               "A finished branch hands its time up; only the part not counted before is new")
    try expect(measure([seen, [row(101, 1, 1, 0), row(102, 101, 2, 502, 304)]]) == [nil, 6], "The parent that is still running collects its own child")
    try expect(measure([seen, [row(101, 1, 1, 2)], [row(101, 1, 1, 3)], [row(101, 1, 1, 4, 801)]], waiting: [[], [102], [102], []]) == [nil, 2, 1, 2],
               "A result collected later does not arrive as a burst")
    try expect(measure([seen, [row(101, 1, 1, 0), row(104, 101, second + 1, 4)]]) == [nil, 4], "A child nobody collected does not hide other work")
    try expect(measure([[row(101, 1, 1, 0)], [row(101, 1, 1, 1, 9000)], [row(101, 1, 1, 2, 9003)]]) == [nil, 1, 4],
               "Time from a long command under another account is not one second of work")
    let nested = [row(101, 1, 1, 0), row(102, 101, 2, 0), row(400, 102, 3, 500), row(401, 400, 4, 200)]
    try expect(measure([nested, [row(101, 1, 1, 0), row(102, 101, 2, 0, 702)]]) == [nil, 2], "Quitting an app started from another app does not count its life there")

    // Terminal (101) > login (root, 55) > shell (102) > tool (103)
    let terminal = MemoryProcess.linked([row(101, 1, 1, 0), row(102, 55, 2, 30), row(103, 102, 3, 50), row(120, 1, 9, 0), row(121, 77, 9, 0)],
                                        parent: { [55: 101, 77: 1][$0] })
    try expect(terminal.map(\.above) == [nil, 101, nil, nil, 1] && terminal[1].parent == 55, "Look past a root process without changing the real parent")
    try expect(MemoryGroup.group(terminal, apps: [app]).first?.members.count == 3, "Commands run in Terminal belong to Terminal")
    try expect(measure([terminal, [row(101, 1, 1, 1, 83)]]) == [nil, 4], "Closing a Terminal tab does not report the shell's whole life")
    try expect(MemoryProcess.parent(of: getpid()) == getppid() && MemoryProcess.parent(of: 1) == 0, "Read parents, including those of root processes")

    let before = MemoryProcess.read(getpid())
    _ = try runCommand(URL(fileURLWithPath: "/bin/sh"), ["-c", "i=0; while [ $i -lt 40000 ]; do i=$((i+1)); done"])
    guard let before, let after = MemoryProcess.read(getpid()) else { throw HouseError("Cannot read this process") }
    try expect(after.childTicks > before.childTicks, "macOS adds a finished child's time to the process that collects it")
    var child: pid_t = 0
    try expect(posix_spawn(&child, "/usr/bin/true", nil, nil, [strdup("true"), nil], nil) == 0, "Start a child")
    for _ in 0..<200 where !MemoryProcess.isUncollected(.init(pid: child, start: 0)) { usleep(10_000) }
    try expect(MemoryProcess.isUncollected(.init(pid: child, start: 0)) && MemoryProcess.read(child) == nil, "Recognise a finished child that is still waiting")
    waitpid(child, nil, 0)
    try expect(!MemoryProcess.isUncollected(.init(pid: child, start: 0)), "A collected child is gone")
}
