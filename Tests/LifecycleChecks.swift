import AppKit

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
    delegate.model = house
    house.diagnosisTab = .reports
    delegate.routeNotification("growth")
    try expect(opened.last == .diagnosis && house.diagnosisTab == .tracking, "A growth alert opens the list of tracked apps")

    // Quitting halfway through a move would lose the record that undoes it
    let app = NSApplication.shared
    try expect(delegate.applicationShouldTerminate(app) == .terminateNow, "Nothing is moving, so quitting is immediate")
    let busy = HouseModel(preferences: preferences)
    delegate.model = busy
    busy.moving = true
    busy.emptying = true
    try expect(delegate.applicationShouldTerminate(app) == .terminateNow, "Finder goes on emptying the Trash without this app")
    busy.emptying = false
    try expect(delegate.applicationShouldTerminate(app) == .terminateCancel, "Quitting waits for files that are being moved")

    // Sorting that is switched on but cannot move anything says so
    let sorting = HouseModel(preferences: preferences)
    sorting.tidySettings = TidySettings()
    try expect(sorting.autoSortIssue == nil, "Sorting that is off has no problem to report")
    sorting.tidySettings.autoSort = 6
    try expect(sorting.autoSortIssue != nil, "No folder to sort")
    sorting.tidySettings.sortTargets = ["/tmp"]
    try expect(sorting.autoSortIssue == nil, "A folder and the standard rules are enough")
    for i in sorting.tidySettings.rules.indices { sorting.tidySettings.rules[i].on = false }
    try expect(sorting.autoSortIssue != nil, "No rule left on")
    sorting.tidySettings.others = true
    try expect(sorting.autoSortIssue == nil, "Files without a rule are still moved")
    sorting.tidyLog = TidyLog.read(from: URL(fileURLWithPath: "/"))
    try expect(sorting.tidyLog.readError != nil && sorting.autoSortIssue != nil, "Without a readable undo record nothing is sorted")
}
