import Foundation

@MainActor func checkLifecycle() throws {
    let domain = "DachsHouse.LifecycleChecks." + UUID().uuidString
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let house = HouseModel(preferences: preferences)
    let now = Date()
    try expect(house.capacityIsStale(now: now), "Read capacity on an empty overview")
    house.disk = VolumePoint(date: now, total: 10, free: 5)
    try expect(!house.capacityIsStale(now: now.addingTimeInterval(299)) &&
               house.capacityIsStale(now: now.addingTimeInterval(300)) &&
               house.capacityIsStale(now: now.addingTimeInterval(-1)), "Read capacity on return only after five minutes or a clock reversal")
    try expect(house.closePolicy == .followMenu && !house.closePolicy.shouldQuit(hasMenu: true) &&
               house.closePolicy.shouldQuit(hasMenu: false), "Default policy retains the existing menu behavior")
    house.closePolicy = .keepRunning
    let restored = HouseModel(preferences: preferences)
    try expect(!restored.closePolicy.shouldQuit(hasMenu: false), "Persist background operation without a menu")
    house.closePolicy = .quit
    try expect(house.closePolicy.shouldQuit(hasMenu: true), "Closing may quit even with menu items enabled")
    preferences.set("invalid", forKey: "windowClosePolicy")
    try expect(HouseModel(preferences: preferences).closePolicy == .followMenu, "Ignore invalid close policy")

    let delegate = HouseDelegate()
    var opened = [Page]()
    delegate.routeNotification("memory")
    delegate.openPage = { opened.append($0) }
    delegate.openPage = { opened.append($0) }
    delegate.routeNotification("unrelated")
    delegate.routeNotification("battery-high")
    delegate.routeNotification("battery-low")
    try expect(opened == [.memory, .battery, .battery], "Queue a cold launch once and route only known alerts")
}
