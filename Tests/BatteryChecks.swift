import Foundation

@MainActor func checkBattery() async throws {
    let domain = "DachsHouse.BatteryChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { preferences.removePersistentDomain(forName: domain) }
    let house = HouseModel(preferences: preferences)
    house.switchPage(.battery)
    try expect(!house.loading && !house.inventoryBusy && house.candidates.isEmpty, "Battery management never scans files")
    let monitor = BatteryMonitor(preferences: preferences)
    monitor.menuInserted = false
    try expect(monitor.showMenu && !monitor.menuInserted, "The menu stays hidden without a battery, without overwriting the preference")
    try expect(monitor.lowAlert == 0 && monitor.highAlert == 0, "Notifications are opt-in")
    monitor.showMenu = false
    monitor.showPercentage = false
    let restored = BatteryMonitor(preferences: preferences)
    try expect(!restored.showMenu && !restored.showPercentage, "Menu visibility and percentage preferences persist")

    let report = #"{"SPPowerDataType":[{},{"sppower_battery_health_info":{"sppower_battery_health":"Good","sppower_battery_cycle_count":56,"sppower_battery_health_maximum_capacity":"96%"}}]}"#
    let profile = BatteryHealth.parse(Data(report.utf8))
    try expect(profile?.capacity == 96 && profile?.status == .normal && profile?.cycles == 56, "System health, maximum capacity and cycles")
    try expect(BatteryHealth.parse(Data()) == nil && BatteryHealth().capacity == nil, "Unavailable health is never zero")
    try expect(BatteryHealth(condition: "Service Recommended").status == .service, "Service recommendation")

    var source: [String: Any] = ["Type":"UPS", "Is Present":true, "Current Capacity":2500, "Max Capacity":5000,
                                  "Power Source State":"Battery Power", "Time to Empty":137]
    try expect(BatteryReading(source: source) == nil, "Ignore external UPS devices")
    source["Type"] = "InternalBattery"
    source["Is Present"] = false
    try expect(BatteryReading(source: source) == nil, "Ignore absent batteries")
    source["Is Present"] = true
    let registry: [String: Any] = ["Amperage":UInt64.max - 999, "Voltage":12300, "Temperature":2840, "CycleCount":57]
    let sample = BatteryReading(source: source, registry: registry, profile: profile)!
    try expect(sample.level == 50 && sample.state == .discharging && sample.estimate == "약 2시간 17분 남음", "Discharge estimate and normalized percentage")
    try expect(sample.health.cycles == 57 && sample.health.capacity == 96 && sample.temperature == 28.4 && sample.watts == -12.3, "Signed current, voltage and temperature")
    source["Power Source State"] = "AC Power"
    source["Time to Full Charge"] = 90
    source["Is Charging"] = true
    let charging = BatteryReading(source: source)!
    try expect(charging.state == .charging && charging.minutes == 90 && charging.symbol.contains("bolt"), "Use charging estimate on AC")
    source["Is Charging"] = false
    try expect(BatteryReading(source: source)?.state == .connected && BatteryReading(source: source)?.minutes == nil, "Connected does not imply charging")
    source["Is Charged"] = true
    try expect(BatteryReading(source: source)?.state == .charged, "Fully charged on AC")
    source["Max Capacity"] = 0
    source["Is Charging"] = true
    source["Time to Full Charge"] = -1
    let unknown = BatteryReading(source: source)!
    try expect(unknown.level == nil && unknown.minutes == nil && unknown.watts == nil, "Never fabricate readings when values are missing")

    let limit = ChargeLimit(current: 100, options: [95, 80, 80, 100, 101, 50, 81])!
    try expect(limit.options == [80, 95, 100] && ChargeLimit(current: 0, options: [80, 100]) == nil, "Hide unsupported system limits")
    var writes: [Int] = []
    let write: (Int) -> Bool = { writes.append($0); return true }
    for target in [50, 85, 100, 101] {
        let ok = await limit.apply(target, write: write, read: { target })
        try expect(!ok && writes.isEmpty, "Invalid, unchanged or unsupported limits cannot write")
    }
    let rejected = await limit.apply(80, write: { _ in false }, read: { 80 })
    try expect(!rejected, "A rejected charge request is never shown as applied")
    var reads = 0
    let accepted = await limit.apply(80, write: write, read: { reads += 1; return reads > 1 ? 80 : 100 })
    try expect(accepted && writes == [80] && reads == 2, "Retry only readback after a delayed change")
    let ignored = await limit.apply(95, write: write, read: { 100 })
    try expect(!ignored && writes == [80, 95], "A successful call without a verified change is not enough")

    try expect(BatteryAlert.crossing(from: nil, to: 10, pluggedIn: false, low: 20, high: 80) == nil, "No notification on startup")
    try expect(BatteryAlert.crossing(from: 21, to: 19, pluggedIn: false, low: 20, high: 80) == .low, "Crossing a low threshold")
    try expect(BatteryAlert.crossing(from: 19, to: 18, pluggedIn: false, low: 20, high: 80) == nil, "No duplicate notification")
    try expect(BatteryAlert.crossing(from: 78, to: 80, pluggedIn: true, low: 20, high: 80) == .high, "Reaching the charging target")
    try expect(BatteryAlert.crossing(from: 78, to: 80, pluggedIn: true, low: 0, high: 0) == nil, "Disabled alerts stay quiet")
    let now = Date()
    func reading(_ secs: Double, _ level: Int?, _ power: String = "Battery Power") -> BatteryReading {
        var info: [String: Any] = ["Type": "InternalBattery", "Max Capacity": 100, "Power Source State": power]
        info["Current Capacity"] = level
        return BatteryReading(source: info, date: now.addingTimeInterval(secs))!
    }
    func observations(_ samples: [BatteryReading?]) -> (alerts: [BatteryAlert], points: [BatteryPoint]) {
        var sequence = BatterySequence()
        var alerts = [BatteryAlert](), points = [BatteryPoint]()
        for sample in samples {
            if let result = sequence.observe(sample, low: 20, high: 80) {
                if let alert = result.alert { alerts.append(alert) }
                BatteryPoint.record(result.point, in: &points)
            }
        }
        return (alerts, points)
    }
    let ac = "AC Power"
    let transient = BatteryMonitor(preferences: preferences)
    transient.showMenu = true
    await transient.setAlert(.low, level: 20, authorize: { false })
    try expect(transient.alertError != nil && transient.lowAlert == 0, "Denied permission leaves battery alerts disabled")
    await transient.setAlert(.low, level: 20, authorize: { true })
    try expect(transient.accept(nil) == nil && !transient.menuInserted, "No battery on first read keeps the menu hidden")
    try expect(transient.accept(reading(0, 21)) == nil && transient.menuInserted, "Presence enables the menu without a startup alert")
    try expect(transient.accept(nil) == nil && transient.reading == nil && transient.menuInserted, "Transient read failure keeps menu available and clears the displayed value")
    try expect(transient.accept(reading(600, 19))?.0 == .low && transient.points.count == 2, "The monitor compares the last valid charge")
    try expect(transient.accept(reading(610, 18)) == nil, "A crossing only triggers once")
    for missing in [nil, reading(300, nil), reading(300, 19, "Unknown")] {
        let discharge = observations([reading(0, 21), missing, reading(600, 19), reading(610, 18)])
        try expect(discharge.alerts == [.low] && discharge.points.count == 2, "One low alert across a transient gap")
    }
    for missing in [nil, reading(300, nil, ac), reading(300, 80, "Unknown")] {
        let charge = observations([reading(0, 79, ac), missing, reading(600, 81, ac), reading(610, 82, ac)])
        try expect(charge.alerts == [.high] && charge.points.map(\.connected) == [true, true], "A missing level or unknown power is not a disconnect")
    }
    try expect(observations([reading(0, 21), reading(900, 19)]).alerts.isEmpty, "Start over after a long gap")
    try expect(observations([reading(0, 21), reading(-1, 19)]).alerts.isEmpty, "Start over after a clock reversal")
    try expect(observations([reading(0, 21, ac), reading(1, 19)]).alerts.isEmpty, "Never cross a low threshold across power sources")
    try expect(observations([reading(0, 79), reading(1, 80, ac)]).alerts.isEmpty, "Never cross a high threshold across power sources")
    try expect(observations([reading(0, 21), reading(1, nil, ac), reading(2, 19)]).alerts.isEmpty, "A known power change resets the baseline even without a level")
    let interrupted = observations([reading(0, 21), reading(1, nil, ac), reading(2, 19)]).points
    try expect(interrupted.count == 2 && interrupted[0].connection(until: interrupted[1]) == nil,
               "An unmeasured power switch also separates historical samples")
    let corrected = observations([reading(-1800, 80), reading(-1500, 79), reading(-1200, 78),
                                  reading(-1150, 75), reading(-1100, 77), reading(-900, 76),
                                  reading(-600, 75), reading(-300, 74), reading(0, 73)]).points
    try expect(corrected.contains { $0.level == 77 && $0.startsSegment == true } &&
               BatteryUsage(points: corrected, events: [], now: now).latest == nil,
               "A level rise between saved samples breaks discharge analysis even below the last stored level")
    let shortSleep = BatteryMonitor(preferences: preferences)
    _ = shortSleep.accept(reading(-200, 21))
    shortSleep.setSleeping(true)
    shortSleep.setSleeping(false)
    _ = shortSleep.accept(reading(-110, nil))
    try expect(shortSleep.accept(reading(-100, 19)) == nil && shortSleep.points.count == 2 &&
               shortSleep.points[0].connection(until: shortSleep.points[1]) == nil,
               "A short sleep breaks low alerts and forces a new reading even inside the coalescing interval")
    try expect(BatteryMonitor(preferences: preferences).points.last?.startsSegment == true,
               "The first valid sample after wake still starts a new segment after relaunch")
    _ = shortSleep.accept(reading(-90, 22))
    try expect(shortSleep.accept(reading(-80, 20))?.0 == .low, "Resume alerts on the next real crossing")
    let transitions = observations([reading(0, 72), reading(10, 72, ac), reading(20, 73), reading(930, 65)]).points
    try expect(transitions.count == 4 && transitions[0].connection(until: transitions[1]) == false &&
               transitions[1].connection(until: transitions[2]) == true && transitions[2].connection(until: transitions[3]) == nil,
               "Color by the previous power source and skip long gaps")
    var history: [BatteryPoint] = []
    for offset in [-86401, -300, -250, -200, 0] {
        BatteryPoint.record(BatteryPoint(date: now.addingTimeInterval(Double(offset)), level: 60, connected: offset >= -200), in: &history)
    }
    try expect(history.count == 2 && !history[0].connected && history[1].connected, "Keep one day, coalesce readings and retain power transitions")
    try checkBatteryUsage(now: now)
}

private func checkBatteryUsage(now: Date) throws {
    func point(_ minute: Int, _ level: Int, plugged: Bool = false) -> BatteryPoint {
        BatteryPoint(date: now.addingTimeInterval(Double(minute * 60)), level: level, connected: plugged)
    }
    let legacy = try JSONDecoder().decode(BatteryPoint.self, from: Data(#"{"date":0,"level":75,"connected":false}"#.utf8))
    try expect(legacy.startsSegment == nil, "Read existing battery history without a segment marker")
    let input = (0...24).map { n -> BatteryPoint in
        let used = min(n, 6) + min(6, max(0, n - 6)) * 2 + min(6, max(0, n - 12)) * 3 + max(0, n - 18) * 4
        return point(n * 5 - 120, 96 - used)
    }
    let usage = BatteryUsage(points: input, events: [], now: now)
    try expect(usage.latest?.rate == 48 && usage.latest?.end.level == 36 && usage.typical == 24 &&
               usage.comparisonCount == 3, "Use non-overlapping discharge windows and exclude the latest from its median")
    let fewer = BatteryUsage(points: Array(input.dropFirst()), events: [], now: now)
    try expect(fewer.typical == nil && fewer.comparisonCount == 2, "Require three prior windows")
    let last = Array(input.suffix(7))
    let sleep = HouseEvent(kind: .sleep, date: point(-12, 0).date, start: point(-14, 0).date, before: 52, after: 48)
    let interrupted = BatteryUsage(points: last, events: [sleep], now: now)
    try expect(interrupted.latest == nil && interrupted.sleep == sleep, "Separate short sleep from active use in legacy data")
    for replacement in [point(-15, 48, plugged: true), point(-15, 60), point(-15, -1),
                        BatteryPoint(date: point(-15, 48).date, level: 48, connected: false, startsSegment: true)] {
        var broken = last
        broken[3] = replacement
        try expect(BatteryUsage(points: broken, events: [], now: now).latest == nil,
                   "Do not bridge charging, rising percentages, corrupt levels or an interrupted measurement")
    }
    let gap = [point(-30, 80), point(-15, 79), point(-5, 78), point(0, 77)]
    try expect(BatteryUsage(points: gap, events: [], now: now).latest == nil, "A fifteen minute gap breaks a discharge window")
    let stale = BatteryUsage(points: last, events: [sleep], now: now.addingTimeInterval(86401))
    try expect(stale.latest == nil && stale.sleep == nil, "Expire old activity and discharge samples")
    let flat = stride(from: -32, through: 0, by: 8).map { point($0, 67) }
    try expect(BatteryUsage(points: flat, events: [], now: now).latest?.rate == 0,
               "Distinguish a measured flat window from unavailable observations")
    try expect([360, 270, 90, 45, 1440].map(minutesAgo) == ["6시간 전", "4시간 30분 전", "1시간 30분 전", "45분 전", "24시간 전"],
               "Marks between hours on the six-hour axis do not switch to minutes alone")
}
