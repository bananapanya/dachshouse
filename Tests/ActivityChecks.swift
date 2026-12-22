import AppKit

@MainActor func checkActivity() throws {
    let id = "DachsHouse.ActivityChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let model = HouseModel(preferences: prefs)
    let memory = MemoryMonitor(preferences: prefs)
    let network = NetworkMonitor(preferences: prefs)
    let delegate = HouseDelegate()
    delegate.model = model
    delegate.memory = memory
    delegate.network = network
    try expect(!model.dashboardInserted && !network.menuInserted && network.cadence == nil,
               "Keep existing menu defaults and do not start a network timer")
    model.dashboardInserted = true
    try expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(.shared) &&
               !model.menuOptions.showsValue(.dashboard) && model.menuOptions[.dashboard] == .dachs, "Integrated menu is a Dachs icon by default")
    memory.display(.dashboard, visible: true)
    network.display(.dashboard, visible: true)
    try expect(memory.needsCPU && !memory.needsProcesses && network.cadence == 2, "Dashboard shows aggregate readings only")
    memory.display(.dashboard, visible: false)
    network.display(.dashboard, visible: false)
    try expect(!memory.needsCPU && !memory.needsProcesses && memory.cadence == 300 && network.cadence == nil,
               "Closing the dashboard returns to idle")
    model.dashboardInserted = false
    network.menuInserted = true
    model.menuOptions.networkValue = .upload
    try expect(network.cadence == 5 && !delegate.applicationShouldTerminateAfterLastWindowClosed(.shared) &&
               NetworkMonitor(preferences: prefs).menuInserted && HouseModel(preferences: prefs).menuOptions.networkValue == .upload,
               "An independent network label survives a restart")
    network.display(.page, visible: true)
    network.display(.popup, visible: true)
    network.display(.page, visible: false)
    try expect(network.cadence == 2, "A visible popup still needs samples")
    network.display(.popup, visible: false)
    try expect(network.cadence == 5 && !memory.needsProcesses, "Network does not trigger process walks")
    network.setSleeping(true)
    try expect(network.cadence == nil, "Sleeping stops polling even when the network menu remains enabled")
    network.setSleeping(false)
    try expect(network.cadence == 5, "Waking restores the network menu cadence")
    model.menuOptions[.network] = .chart
    model.menuOptions[.cpu] = .chart
    model.menuOptions[.battery] = .chart
    let saved = HouseModel(preferences: prefs).menuOptions
    try expect(saved[.network] == .chart && saved[.cpu] == .chart && saved[.battery] == .standard,
               "Offer menu graphs only for supported measurements")

    let now = Date()
    func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    var transfer = TransferHistory()
    let first = ["en0": TransferCounters(down: 300, up: 800)]
    let second = ["en0": TransferCounters(down: 800, up: 840)]
    func fastest(_ gigabits: UInt64) -> TimeInterval { TransferCounters.longestInterval(["en0": .init(down: 0, up: 0, speed: gigabits * 1_000_000_000), "en1": .init(down: 0, up: 0)]) }
    try expect(fastest(0) == .infinity && fastest(1) >= 5 && fastest(5) == 2 && fastest(10) == 1 && fastest(40) == 1,
               "Read fast links often enough that 32-bit counters stay unambiguous")
    transfer.observe(first, time: 10, date: at(-10))
    try expect(transfer.rate == nil, "Wait for a second snapshot")
    transfer.observe(second, time: 12, date: at(-8))
    try expect(transfer.rate?.down == 250 && transfer.rate?.up == 20, "Use elapsed time for network rates")
    transfer.observe(second, time: 12.01, date: at(-7.99))
    try expect(transfer.rate?.down == 250 && transfer.samples.count == 1, "Ignore duplicate callbacks when opening a popup")
    var restarted = transfer
    restarted.observe(first, time: 12.1, date: at(-7.9))
    try expect(restarted.rate == nil, "Do not discard a counter reset inside the duplicate callback window")
    restarted.observe(second, time: 14.1, date: at(-5.9))
    try expect(restarted.rate?.startsSegment == true && restarted.received == 1000 && restarted.sent == 80,
               "The first post-reset rate starts from the new counters and excludes the discontinuity")
    transfer.observe(first, time: 13, date: at(-7))
    try expect(transfer.rate == nil, "Do not underflow a reset counter")
    transfer.observe(["en1": .init(down: 5000, up: 1000)], time: 16, date: at(-4))
    try expect(transfer.rate == nil, "New interface starts a new comparison")
    transfer.pause()
    transfer.observe(second, time: 18, date: at(-2))
    transfer.observe(second, time: 42, date: now)
    try expect(transfer.rate == nil && transfer.samples.count == 1, "Skip long gaps and sleep")
    transfer.observe(["en0": .init(down: 1000, up: 920)], time: 44, date: at(2))
    transfer.observe(["en0": .init(down: 1100, up: 1080)], time: 46, date: at(4))
    try expect(transfer.samples.map(\.startsSegment) == [true, true, false] &&
               NetworkMenuValue.download.bars(transfer) == [1, 0.5] && NetworkMenuValue.upload.bars(transfer) == [0.5, 1],
               "Restart graphs at discontinuities and scale only the selected direction")
    try expect(["en0", "en12", "pdp_ip0"].allSatisfy(TransferCounters.includes) &&
               !["lo0", "utun5", "awdl0", "bridge0", "en"].contains(where: TransferCounters.includes),
               "Exclude tunnel, loopback and bridge counters")

    model.beginSleep(date: at(-500), level: 74)
    model.endSleep(date: at(-60), level: 71)
    model.endSleep(date: at(-59), level: 68)
    try expect(model.events.count == 1 && model.events[0].before == 74 && model.events[0].after == 71,
               "Record only paired sleep and wake observations")
    model.record(.init(kind: .trash, date: at(-25), count: 3, bytes: 100_000_000))
    model.record(.init(kind: .empty, date: at(-22), bytes: 400_000))
    let restored = HouseModel(preferences: prefs)
    try expect(restored.events == model.events, "Restore aggregate activity only")
    let keys = try JSONSerialization.jsonObject(with: prefs.data(forKey: "houseEvents")!) as! [[String: Any]]
    try expect(keys.allSatisfy { Set($0.keys).isSubset(of: ["kind", "count", "date", "bytes", "start", "before", "after"]) },
               "No paths, app names, PIDs or login items in activity history")
    let expired = HouseEvent(kind: .sort, date: at(-86401))
    prefs.set(try JSONEncoder().encode([expired] + model.events), forKey: "houseEvents")
    _ = HouseModel(preferences: prefs)
    let trimmed = try JSONDecoder().decode([HouseEvent].self, from: prefs.data(forKey: "houseEvents")!)
    try expect(trimmed == model.events, "Remove expired events on launch even without new activity")
    func pressure(_ time: Double, _ value: MemoryPressure) -> MemoryPoint {
        MemoryPoint(MemoryReading(date: at(time), total: 1024, pageSize: 4096, vm: vm_statistics64(), swap: nil, pressure: value)!)
    }
    let rows = ActivityRow.timeline(memory: [pressure(-120, .critical), pressure(-55, .normal), pressure(-45, .critical), pressure(-35, .normal)],
                                    power: [.init(date: at(-90), level: 75, connected: false),
                                            .init(date: at(-58), level: 71, connected: true),
                                            .init(date: at(-28), level: 72, connected: false)],
                                    disk: [.init(date: at(-40), total: 900_000_000, free: 200_000_000),
                                           .init(date: at(-20), total: 900_000_000, free: 400_000_000)],
                                    events: model.events + [.init(kind: .sort, date: at(-86401))], now: now)
    try expect(rows.count == 8 && rows[0].category == .disk && rows.filter { $0.category == .power }.count == 1 &&
               rows.filter { $0.title.contains("정상 복귀") }.map(\.date) == [at(-35)],
               "Merge recent changes, keep a ten-second event and never infer transitions across sleep")
    let resumed: [BatteryPoint] = [.init(date: at(-15), level: 75, connected: true),
                                   .init(date: at(-10), level: 74, connected: false, startsSegment: true)]
    try expect(ActivityRow.timeline(memory: [], power: resumed, disk: [], events: [], now: now).isEmpty,
               "Do not infer a power switch when monitoring resumes")
    model.observeThermal(.nominal, at: at(-21))
    model.observeThermal(.serious, at: at(-20), cpu: (at(-22), 0.923))
    model.observeThermal(.serious, at: at(-19))
    model.observeThermal(.critical, at: at(-18), cpu: (at(-49), 1))
    model.observeThermal(.nominal, at: at(-17), cpu: (at(-16), 0.2))
    let thermal = HouseModel(preferences: prefs).events.filter { $0.kind == .thermal }
    try expect(thermal.count == 3 && thermal[0].systemCPU == 92 && thermal[1].systemCPU == nil &&
               thermal[2].systemCPU == nil && thermal[2].row.title.contains("정상 복귀") &&
               thermal.allSatisfy { $0.row.category == .thermal && $0.row.destination == .diagnosis },
               "Persist thermal changes once, including only fresh system CPU measurements")
    model.observeThermal(.serious, at: at(-15))
    model.beginSleep(date: at(-14), level: nil)
    model.observeThermal(.nominal, at: at(-13))
    model.endSleep(date: at(-10), level: nil)
    model.observeThermal(.nominal, at: at(-9))
    model.observeThermal(.fair, at: at(-8), cpu: (at(-15), 0.8))
    try expect(model.events.filter { $0.kind == .thermal }.count == 5 && model.events.last?.systemCPU == nil,
               "Do not report recovery or reuse pre-sleep CPU at wake")
    var run = DiagnosticRun()
    _ = run.record(pressure(-31, .normal), groups: nil, cpu: [:], thermal: .fair)
    _ = run.record(pressure(-20, .normal), groups: nil, cpu: [:], thermal: .critical)
    let report = run.record(pressure(-1, .normal), groups: nil, cpu: [:], thermal: .nominal)
    try expect(report?.detail.contains("최고 발열 위험") == true, "Keep peak thermal state after cooling during diagnosis")
    let pressureHistory = [pressure(-3610, .warning), pressure(-3590, .normal), pressure(-6, .critical)]
    let connected: [BatteryPoint] = [.init(date: at(-5), level: 75, connected: false),
                                     .init(date: at(-4), level: 75, connected: true)]
    let volumes: [VolumePoint] = [.init(date: at(-5), total: 900_000_000, free: 200_000_000),
                                  .init(date: at(-2), total: 900_000_000, free: 400_000_000),
                                  .init(date: at(-1), total: 900_000_000, free: 910_000_000)]
    let scenarios: [([MemoryPoint], [BatteryPoint], [VolumePoint])] = [
        ([], [], []), (pressureHistory, [], []), (pressureHistory, connected, []), (pressureHistory, connected, volumes)
    ]
    for (levels, outlets, storage) in scenarios {
        func timeline(_ scope: ActivityRow.Scope) -> [ActivityRow] {
            ActivityRow.timeline(memory: levels, power: outlets, disk: storage, events: model.events, now: now, scope: scope)
        }
        let all = timeline(.history(hours: 24, category: nil))
        try expect(timeline(.latest).map(\.id) == all.prefix(1).map(\.id), "Dashboard agrees with the full timeline")
        for category in ActivityRow.Category.allCases {
            let expected = all.filter { $0.category == category && $0.date >= at(-3600) }
            try expect(timeline(.history(hours: 1, category: category)).map(\.id) == expected.map(\.id),
                       "Filter before formatting while retaining the previous observation at the time boundary")
        }
    }
    try expect(ActivityRow.timeline(memory: [], power: [], disk: volumes, events: [], now: now).map(\.date) == [at(-2)],
               "Ignore impossible disk values in activity")

    let dump = """
    Records for UID 12 : other
    UUID: a
    Name: Other
    Identifier: x
    Type: login item (0x4)
    Records for UID 123 : active
    UUID: b
    Name: Owner
    Identifier: app
    Type: app (0x2)
    UUID: c
    Name: Login
    Type: login item (0x4)
    Parent Identifier: app
    Identifier: agent
    Disposition: [enabled, allowed, notified] (0xb)
    URL: file:///Apps/Owner%20Helper.app/
    UUID: d
    Name: Service
    Type: legacy agent (0x10008)
    Identifier: service
    Disposition: [enabled, disallowed, notified] (0x9)
    """
    let entries = LoginEntry.parse(dump, uid: 123)!
    try expect(LoginEntry.parse(dump, uid: 9) == nil &&
               LoginEntry.parse("Records for UID 123 : active\nUUID: b\nType: unsupported\nIdentifier: ab", uid: 123) == nil,
               "An unknown registry format never establishes a baseline")
    try expect(entries.count == 2 && entries.contains { $0.owner == "Owner" && $0.state == .enabled && $0.isRunning(["/Apps/Owner Helper.app"]) } &&
               entries.contains { $0.state == .blocked }, "Respect account scope, parent matches and blocked registration")
    let kinds = ["curated legacy agent (0x90008)", "managed agent (0x20008)", "global login item (0x40004)", "managed app (0x20002)",
                 "legacy daemon (0x10010)", "developer (0x20)", "quicklook (0x800)"]
    let mixed = LoginEntry.parse("Records for UID 123 : active\n" + kinds.map { "UUID: x\nType: \($0)\nIdentifier: \($0)\n" }.joined(), uid: 123)
    try expect(Set(mixed?.map(\.name) ?? []) == Set(kinds.prefix(4)), "Read agents and login items with any prefix; leave out daemons and plug-ins")
    var snapshot = LoginSnapshot()
    snapshot.update(local: [])
    try expect(snapshot.partial && snapshot.date == nil, "Without the registered items there is no time to show")
    snapshot.update(local: [], read: [entries[0]])
    try expect(snapshot.additions.isEmpty && !snapshot.partial, "No false additions on first scan")
    snapshot.update(local: [], read: nil)
    snapshot.update(local: [], read: entries, at: now)
    try expect(snapshot.additions == [entries[1].id], "A failed registry query does not erase the previous baseline")
    snapshot.update(local: [], at: now.addingTimeInterval(60))
    try expect(snapshot.additions == [entries[1].id] && snapshot.date == now && snapshot.rows.count == 2,
               "Reading only the agents again keeps the marks and the time of the registered items")
    let requests = SleepRequest.parsed([55: [["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 255],
                                              ["AssertType": "UserIsActive", "AssertLevel": 255],
                                              ["AssertType": "PreventSystemSleep", "AssertLevel": 0]]])
    try expect(requests.count == 1 && requests.first?.pid == 55, "Only show active, relevant sleep requests")
}
