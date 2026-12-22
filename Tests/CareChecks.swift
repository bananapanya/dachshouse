import AppKit
import UserNotifications

@MainActor func checkCare(in base: URL) async throws {
    let id = "DachsHouse.CareChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let model = HouseModel(preferences: prefs)
    let care = model.care
    try expect(!care.measureAtLaunch && care.warning.percent == 0 && care.busy.isEmpty,
               "No startup measurements, notifications or scans by default")
    let delegate = HouseDelegate()
    delegate.routeNotification("disk-low")
    delegate.model = model
    var page: Page?
    delegate.openPage = { page = $0 }
    try expect(page == .care && care.section == .storage, "Route disk alert on cold launch")
    await care.configureSpace(10) { false }
    try expect(care.warning.percent == 0 && care.errors[.storage] != nil, "Denied alerts stay off")
    await care.configureSpace(10) { true }
    try expect(CareCenter(preferences: prefs).warning.percent == 10, "Store threshold")

    let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(43200)
    func date(_ seconds: Int) -> Date { now.addingTimeInterval(TimeInterval(seconds)) }
    func volume(_ free: Int64, _ seconds: Int = 0, total: Int64 = 100) -> VolumePoint {
        .init(date: date(seconds), total: total * 1_000_000_000, free: free * 1_000_000_000)
    }
    var warning = SpaceWarning(percent: 10)
    let alerts = [11, 10, 9, 11, 10, 12, 8].map { warning.check(volume(Int64($0))) }
    try expect(alerts == [false,true,false,false,false,false,true], "Re-arm only on sustained space recovery")
    let encoded = try JSONEncoder().encode(warning)
    var saved = try JSONDecoder().decode(SpaceWarning.self, from: encoded)
    try expect(!saved.check(volume(9)) && !saved.check(volume(-1)), "No repeats after restart or invalid samples")
    let failed = care.checkSpace(volume(9)) { _ in throw TestFailure(message: "Notification rejected") }
    try expect(care.checkSpace(volume(8)) { _ in } == nil, "Suppress repeats while the notification is pending")
    await failed?.value
    let restarted = CareCenter(preferences: prefs)
    try expect(care.errors[.storage] != nil && restarted.warning == SpaceWarning(percent: 10),
               "A rejected notification must not silence the warning after restart")
    var delivered = [String]()
    await care.checkSpace(volume(8)) { delivered.append($0.identifier) }?.value
    let notified = CareCenter(preferences: prefs)
    try expect(delivered == ["disk-low"] && care.errors[.storage] == nil &&
               notified.checkSpace(volume(7)) { _ in } == nil, "Retry after failure and persist accepted notifications")
    care.checkSpace(volume(12)) { _ in }
    await care.checkSpace(volume(8)) { _ in
        await care.configureSpace(0)
        throw TestFailure(message: "Delayed failure")
    }?.value
    try expect(care.warning.percent == 0 && care.errors[.storage] == nil && CareCenter(preferences: prefs).warning.percent == 0,
               "A late failure cannot re-enable an alert the user has disabled")
    var history = (1...5).reversed().map { volume(20 + Int64($0), -86400 * $0) }
    let forecast = SpaceForecast(history: history, latest: volume(20), threshold: 10, now: now)
    try expect(forecast?.dailyLoss == 1_000_000_000 && forecast?.days == 10, "Estimate time to threshold")
    try expect(SpaceForecast(history: history, latest: volume(25), threshold: 10, now: now) == nil &&
               SpaceForecast(history: history, latest: volume(20), threshold: 10, now: date(9000)) == nil,
               "No projection from zero net loss or stale data")
    let staleTrend = (4...7).reversed().map { volume(20 + Int64($0), -86400 * $0) }
    try expect(SpaceForecast(history: staleTrend, latest: volume(20), threshold: 10, now: now) == nil,
               "A recent sample does not revive a trend interrupted for four days")
    history.append(volume(30, -900, total: 200))
    try expect(SpaceForecast(history: history, latest: volume(20), threshold: 10, now: now) == nil, "Do not cross capacity changes")

    var week = CareWeek()
    for n in 0..<8 { _ = week.observe(date: date((n - 7) * 86400), pressure: .normal) }
    _ = week.observe(date: now, pressure: .critical, thermal: .serious)
    _ = week.observe(date: date(1), pressure: .normal, thermal: .nominal)
    func battery(_ i: Int) -> BatteryPoint { .init(date: date(i * 300), level: 90 - i, connected: false) }
    for n in 1...6 { _ = week.observe(date: battery(n).date, battery: (battery(n - 1), battery(n))) }
    let duplicate = week.observe(date: battery(6).date, battery: (battery(5), battery(6)))
    let gap = week.observe(date: battery(20).date, battery: (battery(6), battery(20)))
    try expect(!gap && !duplicate && week.days.count == 7 && week.days.last?.rate == 12 &&
               week.days.last?.pressure == .critical && week.days.last?.thermal == ProcessInfo.ThermalState.serious.rawValue,
               "Weekly peaks, valid discharge intervals, and seven-day retention")
    let zone = NSTimeZone.default
    defer { NSTimeZone.default = zone }
    NSTimeZone.default = TimeZone(identifier: "Asia/Seoul")!
    var trip = CareWeek()
    for n in 0..<7 { _ = trip.observe(date: date((n - 6) * 86400), pressure: .warning) }
    let home = trip.days.map(\.day), stored = try JSONEncoder().encode(trip)
    NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
    trip = try JSONDecoder().decode(CareWeek.self, from: stored)
    trip.trim(date(60))
    try expect(trip.days.map(\.day) == home && trip.columns(at: date(60)).filter { $0.pressure == .warning }.count >= 6, "The week survives a flight to another time zone")
    try expect(trip.observe(date: date(120), pressure: .critical) && trip.columns(at: date(120)).last?.pressure == .critical, "New readings still count after flying west")
    var plain = try JSONSerialization.jsonObject(with: stored) as! [String: [[String: Any]]]
    plain["days"] = plain["days"]!.map { $0.filter { $0.key != "day" } }
    NSTimeZone.default = TimeZone(identifier: "Asia/Seoul")!
    var old = try JSONDecoder().decode(CareWeek.self, from: JSONSerialization.data(withJSONObject: plain))
    old.trim(date(60))
    try expect(old.days.map(\.day) == home, "Read a week saved before days were stored")
    old.trim(date(40 * 86400))
    try expect(old.days.isEmpty, "Drop days older than a week")
    NSTimeZone.default = zone
    try expect(CareWeek.change(on: now, volumes: [volume(28), volume(27, 60)]) == -1_000_000_000 &&
               CareWeek.change(on: now, volumes: [volume(28), volume(27, 60, total: 120)]) == nil, "Same drive size for daily change")

    let destinations = BackupStatus.parse(["Destinations": [["Name": "Archive", "MountPoint": "/Volumes/Archive"], ["Name": "Offline"]]])
    try expect(destinations?.map(\.mounted) == [true,false] && BackupStatus.parse([String: Any]()) == [] &&
               BackupStatus.parse(nil) == nil && BackupStatus.parse(["unexpected": 1]) == nil, "Offline, unconfigured and unknown backups")
    try expect(BackupStatus.timestamp("2000-12-14-091033\ninvalid\n2999-02-03-123456", now: now) != nil &&
               BackupStatus.timestamp("2999-02-03-123456", now: now) == nil, "Backup timestamp must be valid and in the past")
    let snapshots = ["Destinations": [["SnapshotDates": [date(-500), date(-150), date(100)]]]]
    try expect(BackupStatus.recordedDate(snapshots, now: now) == date(-150), "Last recorded backup excludes future timestamps")
    func drive(_ id: String, _ point: VolumePoint) -> DriveStatus {
        .init(url: base, uuid: id, name: "Archive", category: "", format: nil, writable: nil, smart: nil, capacity: point)
    }
    var log = DriveLog()
    try expect(log.update([drive("one", volume(10))], ifUnchangedSince: nil) &&
               log.update([drive("two", volume(3, 20))], ifUnchangedSince: nil) && log.deltas.isEmpty,
               "Do not mix drives with the same name")
    let initial = log.revision
    log.note(URL(fileURLWithPath: "/Volumes/Archive"), mounted: true)
    try expect(!log.update([drive("one", volume(33, 30))], ifUnchangedSince: initial),
               "Discard a drive query invalidated by a mount event")
    let current = log.revision
    try expect(log.update([drive("one", volume(12, 40))], ifUnchangedSince: current) &&
               log.deltas["one"] == 2_000_000_000 && log.changes.count == 1, "Track changes by UUID from the last valid query")

    let brew = Data(#"{"casks":[{"name":"chrome","current_version":"2.1"}]}"#.utf8)
    let store = Data(#"{"results":[{"bundleId":"org.sample","kind":"mac-software","version":"3.0"}]}"#.utf8)
    try expect(UpdateCheck.outdated(brew)?["chrome"] == "2.1" && UpdateCheck.outdated(store) == nil &&
               UpdateCheck.storeVersion(store, bundle: "org.sample") == "3.0" &&
               UpdateCheck.storeVersion(store, bundle: "org.other") == nil, "Match only the requested app")
    func upgrade(_ token: String) -> String? {
        UpdateCheck.upgradeCommand(.init(token: token, prefix: CaskCatalog.standard[0], attention: false, actions: []))
    }
    try expect(upgrade("tool@1")?.hasSuffix(" upgrade --cask tool@1") == true && upgrade("tool;echo") == nil &&
               upgrade("-option") == nil && upgrade("tool\n") == nil, "Only plain cask identifiers in copied commands")

    let app = MemoryApp(pid: 43, name: "Sample", bundle: "org.sample", url: base.appendingPathComponent("Sample.app"),
                        launched: now, hidden: false)
    let process = MemoryProcess(id: .init(pid: 43, start: 12), parent: 1, name: "node", bytes: 80, peak: 80, resident: 80)
    let group = MemoryGroup(app: app, root: process, members: [process], bytes: 80)
    var session = StartupSession(start: now)
    for s in [0,5,10,30,60] { session.record([group], cpu: [group.id: 0.9], at: date(s)) }
    let login = LoginEntry(id: "sample", name: app.name, category: "", state: .enabled, path: app.url.path, executable: nil, owner: nil)
    try expect(!session.active && !session.interrupted && session.rows.first?.busySeconds == 10 &&
               session.rows.first?.loginState([login]) == "로그인 항목 켬", "Do not count unobserved startup time")
    var late = StartupSession(start: now)
    for s in [0, 57, 62] { late.record([group], cpu: [group.id: s == 57 ? 1.5 : 0.8], at: date(s)) }
    try expect(!late.active && late.elapsed == 60 && late.rows.first?.busySeconds == 3 && late.rows.first?.peak == 0.8,
               "Limit startup load to the first minute and ignore peaks spanning long gaps")
    var interrupted = StartupSession(start: now)
    interrupted.record([group], cpu: [:], at: date(80))
    try expect(interrupted.interrupted && !interrupted.active, "Expire interrupted sessions")

    let sample = LinkQuality.parse(Data(#"{"base_rtt":12.5,"dl_throughput":1234,"ul_throughput":false}"#.utf8))
    try expect(sample?.latency == 12.5 && sample?.down == 1234 && sample?.up == nil &&
               LinkQuality.parse(Data(#"{"error":"offline"}"#.utf8)) == nil, "Keep partial quality measurements distinct from zero")
    var traffic = TransferHistory()
    for t in [0, 2, 40, 41] {
        traffic.observe(["en0": .init(down: UInt64(t * 10), up: UInt64(t))], time: Double(t), date: date(t))
    }
    try expect(traffic.seconds == 3 && traffic.received == 30 && traffic.sent == 3, "Exclude gaps in transfer totals")
    traffic.resetTotals()
    try expect(traffic.seconds == 0 && traffic.received == 0 && traffic.sent == 0, "Reset session totals")

    let cache = base.appendingPathComponent(".npm/_cacache")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    try Data(repeating: 41, count: 16384).write(to: cache.appendingPathComponent("test"))
    let tools = ToolFootprint.list(Layout(home: base, roots: []), apps: [], rows: [process])
    let native = MemoryProcess(id: .init(pid: 9, start: 1), parent: 1, name: "2.1.0", bytes: 70, peak: 70, resident: 70)
    func claude(_ path: String) -> Int? {
        ToolFootprint.list(Layout(home: base, roots: []), apps: [], rows: [native], path: { _ in path }).first { $0.name == "Claude" }?.processes
    }
    try expect(claude("/Users/a/.local/share/claude/versions/2.1.0") == 1 && claude("/opt/other/2.1.0") == 0, "Claude Code names its program after the version")
    let node = tools.first { $0.name == "Node" }
    try expect(tools.count == 5 && node?.memory == 80 && node?.folders.first?.1?.bytes ?? 0 > 0,
               "Measure only recognized tool folders and processes")
}
