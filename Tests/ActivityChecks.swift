import AppKit

@MainActor func checkActivity() throws {
    let id = "DachsHouse.ActivityChecks." + UUID().uuidString
    let prefs = UserDefaults(suiteName: id)!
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
    transfer.observe(first, time: 10, date: at(-10))
    try expect(transfer.rate == nil, "Wait for a second snapshot")
    transfer.observe(second, time: 12, date: at(-8))
    try expect(transfer.rate?.down == 250 && transfer.rate?.up == 20, "Use elapsed time for network rates")
    transfer.observe(second, time: 12.01, date: at(-7.99))
    try expect(transfer.rate?.down == 250 && transfer.samples.count == 1, "Ignore duplicate callbacks when opening a popup")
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
    var snapshot = LoginSnapshot()
    snapshot.update(local: [], registered: [entries[0]])
    try expect(snapshot.additions.isEmpty, "No false additions on first scan")
    snapshot.update(local: [], registered: nil)
    snapshot.update(local: [], registered: entries)
    try expect(snapshot.additions == [entries[1].id], "A failed registry query does not erase the previous baseline")
    let requests = SleepRequest.parsed([55: [["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 255],
                                              ["AssertType": "UserIsActive", "AssertLevel": 255],
                                              ["AssertType": "PreventSystemSleep", "AssertLevel": 0]]])
    try expect(requests.count == 1 && requests.first?.pid == 55, "Only show active, relevant sleep requests")
}
