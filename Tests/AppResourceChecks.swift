import AppKit

@MainActor func checkAppResources(in base: URL) throws {
    func file(_ path: String, _ data: Data = Data(repeating: 9, count: 8192)) throws {
        let url = base.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    let bundle = "org.example.Editor"
    let path = "Apps/Editor.app"
    let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle, "CFBundlePackageType": "APPL"],
                                                  format: .xml, options: 0)
    try file(path + "/Contents/Info.plist", info)
    try file(path + "/Contents/Resources/data")
    try file("Library/Caches/" + bundle + "/one")
    try file("Library/Caches/" + bundle + "-copy/two")
    try file("Library/Caches/Editor/not-owned")
    try file("Library/Containers/" + bundle + "/Data/Library/Caches/three")
    try file("Library/Containers/" + bundle + "/Data/Documents/four")
    var layout = Layout(home: base, roots: [base.appendingPathComponent("Apps")])
    let app = layout.inventory()[0]
    let focus = AppFocus(app)
    layout.strayFinder = { fatalError("Measuring one app must never start inventory") }
    guard let usage = layout.measureApp(focus, otherPaths: [], source: app.source) else {
        throw TestFailure(message: "Measure the selected bundle")
    }
    try expect(usage.body.bytes == Usage(app.url).bytes && usage.caches.count == 2 && !usage.shared && !usage.incomplete,
               "Measure the bundle and only its direct and sandbox caches")
    try expect(Set(usage.caches.map(\.id)) == Set(["Library/Caches/" + bundle, "Library/Containers/" + bundle + "/Data/Library/Caches"].map { base.appendingPathComponent($0).path }),
               "Do not claim name-only folders, documents or other bundle prefixes")
    let copy = base.appendingPathComponent("Other/Editor.app")
    try file("Other/Editor.app/Contents/Info.plist", info)
    layout.registeredCopies = { _ in [app.url, copy] }
    try expect(layout.measureApp(focus, otherPaths: [], source: app.source)?.shared == true, "Flag another registered copy")
    func group(_ url: URL, _ start: UInt64) -> MemoryGroup {
        let process = MemoryProcess(id: .init(pid: 64, start: start), parent: 1, name: "Editor", bytes: 200, peak: 400, resident: 300)
        let owner = MemoryApp(pid: 64, name: "Editor", bundle: bundle, url: url, launched: Date(), hidden: false)
        return MemoryGroup(app: owner, root: process, members: [process], bytes: process.bytes)
    }
    let first = group(app.url, 1), second = group(copy, 1), later = group(app.url, 2)
    try expect(focus.matches(first) && !focus.matches(second) && focus.matches(later), "Installation matches the exact path")
    let launch = AppFocus(first)
    try expect(launch.matches(first) && !launch.matches(second) && !launch.matches(later), "Never substitute a different copy or a new process for an open row")
    try expect(launch.otherPaths(apps: [app], running: [first, second]) == [copy.path], "Distinguish a second running copy")
    let alias = base.appendingPathComponent("Apps/Linked.app")
    try fm.createSymbolicLink(at: alias, withDestinationURL: app.url)
    let linked = AppFocus(name: "Linked", bundle: bundle, url: alias)
    layout.registeredCopies = { _ in [app.url] }
    let direct = layout.measureApp(linked, otherPaths: linked.otherPaths(apps: [app], running: [first]), source: app.source)
    try expect(linked.matches(first) && !linked.matches(second) && direct?.body.bytes == Usage(app.url).bytes && direct?.shared == false,
               "An app installed as a link is the app it leads to, not another copy")
    layout.registeredCopies = { _ in [app.url, copy] }

    func open(_ url: URL, _ dock: Bool = true) -> AppFocus.Launch { .init(bundle: bundle, path: AppFocus.path(url), inDock: dock) }
    let reasons = [focus.refusal([open(app.url, false)], protected: false), focus.refusal([open(app.url)], protected: true),
                   focus.refusal([open(copy)], protected: false), focus.refusal([], protected: false), focus.refusal([open(app.url)], protected: false)]
    try expect(Set(reasons).count == 5 && reasons[0].contains("메뉴 막대") && reasons[1].contains("보호") && reasons[2].contains(shortPath(copy)),
               "Say why an app cannot be quit here: menu bar only, protected, another copy, or already gone")

    let link = base.appendingPathComponent("Library/Caches/" + bundle + ".ShipIt")
    try fm.createSymbolicLink(at: link, withDestinationURL: copy)
    let partial = layout.measureApp(launch, otherPaths: [], source: app.source)
    try expect(partial?.incomplete == true && partial?.caches.count == 2 && partial?.cacheText.hasSuffix("+") == true,
               "Do not follow a cache link or report a complete total")
    try expect(Usage.text(0, partial: true) == "확인 불가" && Usage.text(0, partial: false) == diskText(0) && Usage.text(5000, partial: true) == diskText(5000) + "+",
               "Nothing read from an unreadable folder is not zero")
    try file(path + "/Contents/Info.plist", Data())
    try expect(layout.measureApp(launch, otherPaths: [], source: app.source) == nil, "Do not attribute a replacement bundle to the old app")
}

@MainActor func checkMenuOptions() async throws {
    try checkPets()
    let domain = "DachsHouse.MenuChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = HouseModel(preferences: preferences)
    preferences.set(["/Fixture/Apps"], forKey: "appFolders")
    preferences.set(["/Fixture/Projects"], forKey: "projectFolders")
    try expect(model.layout.appRoots.last?.path == "/Fixture/Apps" && model.layout.projectRoots.last?.path == "/Fixture/Projects",
               "The configured preferences suite supplies search paths")
    let monitor = MemoryMonitor(preferences: preferences)
    let delegate = HouseDelegate()
    delegate.model = model
    delegate.memory = monitor
    try expect(!model.diskMenuInserted && !monitor.cpuMenuInserted && !monitor.menuInserted, "New outputs start hidden")
    monitor.cpuMenuInserted = true
    try expect(monitor.needsCPU && !monitor.needsProcesses && monitor.cadence == 15 &&
               !delegate.applicationShouldTerminateAfterLastWindowClosed(.shared), "CPU alone keeps only aggregate sampling active")
    monitor.display(.cpuMenu, visible: true)
    try expect(monitor.cadence == 5 && !monitor.needsProcesses, "CPU popup never walks processes")
    monitor.display(.cpuMenu, visible: false)
    monitor.cpuMenuInserted = false
    model.diskMenuInserted = true
    try expect(!monitor.needsCPU && !monitor.needsProcesses && monitor.cadence == 300 &&
               !delegate.applicationShouldTerminateAfterLastWindowClosed(.shared), "Disk alone keeps the app alive without memory scans")
    monitor.display(.detail, visible: true)
    monitor.setWindowVisible(true)
    try expect(monitor.needsProcesses && !monitor.needsCPU, "Installed app detail reads running processes")
    monitor.setWindowVisible(false)
    try expect(!monitor.needsProcesses && monitor.cadence == 300, "Minimized detail returns to idle")
    monitor.display(.detail, visible: false)
    model.menuOptions[.cpu] = .paw
    model.menuOptions[.disk] = .none
    model.menuOptions[.battery] = .dachs
    model.menuOptions.setValue(false, for: .memory)
    model.menuOptions.diskValue = .percent
    monitor.cpuMenuInserted = true
    let restored = HouseModel(preferences: preferences)
    let options = restored.menuOptions
    try expect(restored.diskMenuInserted && MemoryMonitor(preferences: preferences).cpuMenuInserted &&
               options[.cpu] == .paw && options[.battery] == .dachs && options[.disk] == .none &&
               !options.showsValue(.memory) && options.showsValue(.cpu), "Restore independent output settings")
    try expect(options.glyph(.disk, valueVisible: false) == .standard, "Never produce an empty status button")
    let space = VolumePoint(date: Date(), total: 1_000_000_000, free: 215_000_000)
    try expect(space.freeText == diskText(215_000_000) + " · 21%" && DiskMenuValue.percent.text(space) == "79%",
               "The popup shows free space with its share, and the two shares add up to 100")
    try expect(VolumePoint(date: Date(), total: 0, free: 0).freeText == "—" && VolumePoint(date: Date(), total: 10, free: 11).freeText == "—",
               "A volume that could not be read has no share")
    var pages = vm_statistics64()
    pages.internal_page_count = 60
    pages.wire_count = 6
    let used = MemoryReading(total: 100 * 16384, pageSize: 16384, vm: pages, swap: nil, pressure: .normal)
    try expect(used?.usedText == memoryText(66 * 16384) + " · 66%", "The popup shows used memory with its share")
    try expect(options.diskValue.text(VolumePoint(date: Date(), total: 100, free: 36)) == "64%" &&
               options.diskValue.text(nil) == "—", "Format space used and missing readings")
    let battery = BatteryMonitor(preferences: preferences), network = NetworkMonitor(preferences: preferences)
    for metric in MenuMetric.allCases {
        for glyph in metric.glyphs {
            model.menuOptions[metric] = glyph
            for visible in [false, true] {
                if metric == .battery { battery.showPercentage = visible }
                else { model.menuOptions.setValue(visible, for: metric) }
                let readout = MenuReadout(metric, model: model, memory: monitor, battery: battery, network: network)
                // The numbered gauge draws the value inside the icon instead of beside it.
                try expect((readout.text != nil) == (visible && glyph != .gaugeValue) &&
                           (readout.image != nil) == (glyph != .none || !visible),
                           "Menu readout for \(metric) / \(glyph) with value visibility \(visible)")
                try expect(readout.picture.map { $0.accessibilityDescription == readout.name && $0.size.height > 0 } ?? true,
                           "\(metric) / \(glyph) has a name in the menu bar")
                let layout = model.menuOptions.layout(metric, valueVisible: visible)
                try expect(layout == (glyph == .none && visible ? .value : visible || glyph == .gaugeValue ? .both : .icon),
                           "Describe \(metric) / \(glyph) as icon, value or both")
            }
        }
    }
    try expect(!MenuMetric.network.glyphs.contains(.ring) && MenuMetric.battery.glyphs.contains(.gaugeValue) &&
               !MenuMetric.battery.glyphs.contains(.gauge), "Offer gauges only for readings with a percentage")
    let rate = TransferRate(date: Date(), down: 12_000, up: 3_000, startsSegment: false)
    try expect(NetworkMenuValue.allCases.allSatisfy { $0.text(rate).contains { "↓↑".contains($0) } } &&
               !MenuMetric.network.symbol.contains("arrow") && MenuArt.symbol(MenuMetric.network.symbol) != nil,
               "Network values carry the arrows, so the icon beside them has none")
    model.menuOptions.parts = [.network, .cpu, .dashboard, .cpu]
    try expect(model.menuOptions.parts == [.cpu, .network], "Keep integrated values unique and in menu bar order")
    model.menuOptions[.dashboard] = .dachs
    for style in MenuPartStyle.allCases {
        model.menuOptions.partStyle = style
        let readout = MenuReadout(.dashboard, model: model, memory: monitor, battery: battery, network: network)
        try expect(readout.image != nil && readout.text == nil, "Draw integrated values as one item in \(style)")
    }
    model.disk = VolumePoint(date: Date(), total: 100, free: 36)
    // An item whose reading did not change keeps the same picture object, so macOS has nothing to redraw.
    model.menuOptions[.disk] = .gauge
    let before = MenuReadout(.disk, model: model, memory: monitor, battery: battery, network: network).picture
    try expect(before != nil && MenuReadout(.disk, model: model, memory: monitor, battery: battery, network: network).picture === before,
               "A reading that did not change keeps its picture")
    model.disk = VolumePoint(date: Date(), total: 100, free: 35)
    let after = MenuReadout(.disk, model: model, memory: monitor, battery: battery, network: network)
    try expect(after.picture !== before && after.picture?.accessibilityDescription == after.name, "A new reading gets a new picture with its own name")
    // Each item hears only about its own change. Setting an item again makes macOS redraw it on every display.
    let scenes = HouseScenes(model: model, battery: battery, memory: monitor, network: network)
    var told = [MenuMetric: Int]()
    let listening = MenuMetric.allCases.map { metric in scenes.faces[metric]!.objectWillChange.sink { told[metric, default: 0] += 1 } }
    try expect(scenes.inserted.contains(.disk) && scenes.inserted.contains(.cpu) && !scenes.inserted.contains(.battery) &&
               scenes.faces[.disk]?.shown?.output.picture === after.picture && scenes.faces[.battery]?.shown == nil,
               "Only the items in the menu bar are drawn")
    scenes.refresh()
    monitor.objectWillChange.send()
    try await Task.sleep(for: .milliseconds(30))
    try expect(told.isEmpty, "A sample that changes nothing an item shows leaves every item alone")
    model.disk = VolumePoint(date: Date(), total: 100, free: 36)
    try await Task.sleep(for: .milliseconds(30))
    try expect(told == [.disk: 1] && scenes.faces[.disk]?.shown?.output.name == "저장 공간 64%",
               "A new reading reaches its own item and no other")
    let memoryShown = monitor.menuInserted
    for visible in [!memoryShown, memoryShown] {
        told = [:]
        var heard = 0
        let scene = scenes.objectWillChange.sink { heard += 1 }
        monitor.menuInserted = visible
        // MenuBarExtra writes its visibility back when its scene updates. A scene told a turn late would undo the switch.
        try expect(heard == 1, "The scenes hear of a switch in the turn it is made")
        scene.cancel()
        try await Task.sleep(for: .milliseconds(30))
        try expect(scenes.inserted.contains(.memory) == visible && (scenes.faces[.memory]?.shown != nil) == visible &&
                   told[.memory] == 1 && told[.disk] == nil, "An item is drawn only while it is switched on (\(visible))")
    }
    listening.forEach { $0.cancel() }
    model.menuOptions[.disk] = .standard
    let shared = DachsRunner.image(age: .adult, color: false, frame: 0)
    try expect(MenuReadout(.disk, model: model, memory: monitor, battery: battery, network: network).name == "저장 공간 64%" &&
               MenuReadout(.dashboard, model: model, memory: monitor, battery: battery, network: network).name == "CPU, 네트워크" &&
               MenuArt.named(shared, "CPU 12%").isTemplate == shared.isTemplate && shared.accessibilityDescription != "CPU 12%",
               "Read each value with its name and leave shared drawings alone")
    let reopened = HouseModel(preferences: preferences).menuOptions
    try expect(reopened.parts == [.cpu, .network] && reopened.partStyle == .labels, "Restore integrated values")
    model.menuOptions.parts = []
    try expect(model.menuOptions.settings["parts"] == nil, "An empty integrated item returns to its icon")
    func gather(_ metrics: [MenuMetric], hidingItems: Bool = true) {
        MenuVisibility.gather(metrics, hidingItems: hidingItems, model: model, memory: monitor, battery: battery, network: network)
    }
    func split() { MenuVisibility.split(model: model, memory: monitor, battery: battery, network: network) }
    model.dashboardInserted = false
    model.diskMenuInserted = false
    monitor.cpuMenuInserted = true
    gather([.network], hidingItems: false)
    try expect(model.dashboardInserted && model.menuOptions.parts == [.network], "Adding a value shows the integrated item")
    gather([.cpu])
    try expect(model.menuOptions.parts == [.cpu, .network] && !monitor.cpuMenuInserted,
               "Gathering the separate items keeps the values that were already there")
    split()
    try expect(model.menuOptions.parts.isEmpty && !model.dashboardInserted && monitor.cpuMenuInserted &&
               network.menuInserted && !model.diskMenuInserted, "Splitting hides an integrated item that only held values")
    model.dashboardInserted = true
    gather([.cpu])
    split()
    try expect(model.dashboardInserted && monitor.cpuMenuInserted, "Splitting keeps an integrated item that was on before")
}
