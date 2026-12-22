import AppKit

@MainActor func checkAwake() throws {
    let domain = "DachsHouse.AwakeChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { preferences.removePersistentDomain(forName: domain) }

    // Nothing here reaches macOS: a check must never keep the Mac awake.
    var held = [UInt32: Bool](), next: UInt32 = 0, holds = true
    let power = AwakePower(hold: { display in
        guard holds else { return nil }
        next += 1
        held[next] = display
        return next
    }, release: { held[$0] = nil })
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    var now = AwakeConditions(date: start, pluggedIn: true, level: 80)
    var ends = [AwakeEnd]()
    func keeper() -> AwakeKeeper {
        let keeper = AwakeKeeper(preferences: preferences, power: power)
        keeper.conditions = { now }
        keeper.ended = { _, reason, _ in ends.append(reason) }
        return keeper
    }

    let awake = keeper()
    try expect(awake.session == nil && awake.minutes == 60 && awake.floor == 20 && !awake.display,
               "Off at launch, an hour by default, and released at 20% on battery")
    awake.update()
    awake.stop()
    try expect(held.isEmpty && next == 0 && ends.isEmpty, "Nothing is asked of macOS while it is off")

    awake.start()
    try expect(awake.session == AwakeSession(start: start, end: start.addingTimeInterval(3600)) &&
               Array(held.values) == [false], "On: the system stays awake and the display may sleep")
    awake.update()
    try expect(next == 1, "A new reading does not ask macOS again")
    awake.display = true
    try expect(Array(held.values) == [true] && next == 2, "The display option replaces the request, never adds one")
    now.date = start.addingTimeInterval(600)
    awake.minutes = 30
    try expect(awake.session?.end == start.addingTimeInterval(600 + 1800) && held.count == 1 && ends.isEmpty,
               "A new duration counts from now without ending the session")
    awake.minutes = 30
    try expect(awake.session?.start == start.addingTimeInterval(600), "The same duration again changes nothing")
    awake.stop()
    try expect(awake.session == nil && held.isEmpty && ends == [.manual] && awake.last?.reason.note == nil,
               "Turned off by hand: released, with nothing to explain")

    now.pluggedIn = false
    now.level = 21
    awake.start()
    try expect(awake.session != nil && awake.last == nil, "Above the floor on battery it stays on")
    now.level = 20
    awake.update()
    try expect(awake.session == nil && ends.last == .battery && held.isEmpty && awake.last?.reason.note != nil,
               "At the floor on battery it is released, and the reason is kept for the user")
    awake.start()
    try expect(awake.session == nil && ends.suffix(2) == [.battery, .battery], "It cannot be turned on below the floor")
    awake.floor = 0
    now.level = 3
    awake.start()
    try expect(awake.session != nil, "Without a floor the battery never ends it")
    awake.floor = 50
    try expect(awake.session == nil && ends.last == .battery, "Raising the floor applies at once")
    now.pluggedIn = true
    awake.start()
    try expect(awake.session != nil, "On power the level does not matter")
    now.level = nil
    now.pluggedIn = false
    awake.update()
    try expect(awake.session != nil, "A level that could not be read is not a low level")
    now.level = 3
    now.pluggedIn = nil
    awake.update()
    try expect(awake.session != nil, "An unknown power source is not battery power")

    now.thermal = .fair
    awake.update()
    try expect(awake.session != nil, "Slightly warm is not a reason")
    now.thermal = .serious
    awake.update()
    try expect(awake.session == nil && ends.last == .thermal, "A hot Mac is released whatever the power source")
    now.thermal = .nominal

    now.pluggedIn = true
    awake.minutes = 30
    now.date = start
    awake.start()
    now.date = start.addingTimeInterval(1799)
    awake.update()
    try expect(awake.session != nil, "Not before the time is up")
    now.date = start.addingTimeInterval(1800)
    awake.update()
    try expect(awake.session == nil && ends.last == .timer && held.isEmpty, "Released when the time is up")
    awake.minutes = 0
    awake.start()
    now.date = start.addingTimeInterval(86400 * 3)
    awake.update()
    try expect(awake.session?.end == nil && awake.status == "끌 때까지 켜 둠", "Until turned off has no end")
    awake.stop()

    holds = false
    awake.start()
    try expect(awake.session == nil && ends.last == .failed && awake.last?.reason.note != nil, "A refused request is reported, not shown as on")
    holds = true
    try expect(held.isEmpty, "Every request made was released")

    let restored = keeper()
    try expect(restored.minutes == 0 && restored.floor == 50 && restored.display && restored.session == nil,
               "Options persist; the session itself never does")
    preferences.set(45, forKey: "awakeMinutes")
    preferences.set(7, forKey: "awakeFloor")
    try expect(keeper().minutes == 60 && keeper().floor == 20, "Unknown saved values fall back to the defaults")

    // In the app
    let house = HouseModel(preferences: preferences, power: power)
    let delegate = HouseDelegate()
    delegate.model = house
    let app = NSApplication.shared
    try expect(delegate.applicationShouldTerminateAfterLastWindowClosed(app), "Without a menu item, closing the last window quits")
    house.awake.conditions = { now }
    // Records older than a day are dropped when they are read back.
    let began = Date().addingTimeInterval(-120)
    now.date = began
    house.awake.start()
    try expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(app), "Closing the window does not end a session silently")
    house.closePolicy = .quit
    try expect(delegate.applicationShouldTerminateAfterLastWindowClosed(app), "The user's choice to quit on close still wins")
    now.date = began.addingTimeInterval(120)
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    try expect(house.awake.session == nil && held.isEmpty, "Quitting releases the request")
    let event = house.events.last
    try expect(event?.kind == .awake && event?.start == began && event?.reason == "quit" && event?.row.category == .sleep &&
               event?.row.title == "앱 종료로 잠자기 방지 해제" && event?.row.destination == .background,
               "The end of a session is in the activity record, with the sleep records")
    try expect(HouseModel(preferences: preferences, power: power).events.last?.kind == .awake, "The record survives a relaunch")
    let old = try JSONDecoder().decode([HouseEvent].self, from: Data(#"[{"kind":"sleep","date":0}]"#.utf8))
    try expect(old.first?.reason == nil, "Records saved before this version still read")
    try expect(HouseEvent(kind: .awake, date: start, reason: "later").row.title == "잠자기 방지 해제", "An unknown reason still makes a row")
}
