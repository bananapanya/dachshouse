import Foundation

@MainActor func checkLifecycle() throws {
    let domain = "DachsHouse.LifecycleChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { preferences.removePersistentDomain(forName: domain) }
    let house = HouseModel(preferences: preferences)
    let pages = PageGroup.allCases.flatMap(\.pages)
    try expect(pages.count == Page.allCases.count && Set(pages) == Set(Page.allCases),
               "Sidebar and Go menu contain every page exactly once")
    let numbers: [Page] = [.mac, .overview, .apps, .dev, .agents, .remains, .tidy, .trash, .battery, .memory]
    try expect(numbers.map(\.shortcutLabel) == (0...9).map { "⌘\($0)" } &&
               Set(pages.map(\.shortcutLabel)).count == pages.count, "Unique navigation shortcuts preserve Command-0 through 9")
    try expect(!house.compactSidebar, "First launch shows navigation labels")
    house.compactSidebar = true
    let complete = try JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":100,"partial":false}"#.utf8))
    let partial = try JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":50,"partial":true}"#.utf8))
    try expect(Usage.totalText([nil]) == "—" && Usage.totalText([complete]) == diskText(100) &&
               Usage.totalText([complete, nil]) == diskText(100) + "+" &&
               Usage.totalText([complete, partial]) == diskText(150) + "+", "Unknown and partial sums remain distinguishable")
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
    try expect(restored.compactSidebar, "Restore compact navigation on relaunch")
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
