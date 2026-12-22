import AppKit

@MainActor func checkWidgetBoard() throws {
    let domain = "DachsHouse.BoardChecks"
    let prefs = UserDefaults(suiteName: domain)!
    prefs.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: domain) }
    let legacy = WidgetOptions(enabled: true, compact: true, content: .battery, skin: .snow, age: .puppy)
    prefs.set(try JSONEncoder().encode(legacy), forKey: "widgetOptions")
    let model = HouseModel(preferences: prefs)
    try expect(model.widget == legacy && model.widgetBoard.items.first?.frameName == "DachsWidget",
               "Upgrade one existing panel without changing its preferences or autosave name")
    let oldID = model.widgetBoard.selection
    let next = model.widgetBoard.add()
    model.widget.channels = [.network, .memory, .battery]
    model.widget.skin = .terminal
    let third = model.widgetBoard.add(copy: true)
    model.widget.skin = .walnut
    model.widget.enabled = false
    let restored = HouseModel(preferences: prefs)
    try expect(restored.widgetBoard.items.count == 3 && restored.widgetBoard.selection == third &&
               restored.widgetBoard[oldID] == legacy && restored.widgetBoard[next].skin == .terminal &&
               restored.widgetBoard[third].skin == .walnut && !restored.widgetBoard[third].enabled,
               "Duplicate, edit and reopen independent panels")
    let delegate = HouseDelegate()
    delegate.model = restored
    try expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(.shared),
               "A hidden selection cannot terminate another visible widget")
    try expect(restored.widgetBoard.needsNetwork(visible: [next]) &&
               !restored.widgetBoard.needsNetwork(visible: [oldID, third]),
               "Only visible and enabled widgets can request data")
    var mix = restored.widgetBoard[next]
    try expect(mix.destination(at: .init(x: 45, y: 110)) == .network &&
               mix.destination(at: .init(x: 280, y: 30)) == .memory &&
               mix.destination(at: .init(x: 280, y: 120)) == .battery, "Match double-click targets to three tiles")
    mix.toggle(.cpu)
    mix.toggle(.disk)
    try expect(mix.metrics == [.network, .memory, .battery, .cpu] &&
               mix.destination(at: .init(x: 200, y: 120)) == .mac, "Four slots keep their order")
    mix.toggle(.cpu)
    mix.toggle(.memory)
    mix.toggle(.battery)
    try expect(mix.metrics == [.network, .battery] && mix.destination(at: .init(x: 230, y: 90)) == .battery,
               "Keep both columns when the minimum has been reached")
    restored.widgetBoard.remove(third)
    restored.widgetBoard.remove(next)
    restored.widgetBoard.remove(oldID)
    try expect(restored.widgetBoard.items.count == 1 && restored.widget == legacy, "One editable item always remains")

    let screens = [CGRect(x: 0, y: 0, width: 1800, height: 1169), CGRect(x: -1920, y: 0, width: 1920, height: 1080)]
    let place = CGRect(x: -1840, y: 525, width: 352, height: 176)
    try expect(WidgetBoard.savedFrame("-1840 525 352 176 -1920 0 1920 1050 ", screens: screens) == place &&
               WidgetBoard.savedFrame("80 565 352 176 0 0 1800 1130 ", screens: screens)?.minX == 80,
               "A widget returns to the display it was left on")
    try expect(WidgetBoard.savedFrame("-1840 525 352 176 -1920 0 1920 1050 ", screens: [screens[0]]) == nil &&
               WidgetBoard.savedFrame(nil, screens: screens) == nil && WidgetBoard.savedFrame("80 565", screens: screens) == nil &&
               WidgetBoard.savedFrame("80 565 0 0 0 0 1800 1130 ", screens: screens) == nil,
               "Do not restore a frame on a display that is gone or from an unreadable value")
    let area = CGRect(x: 0, y: 0, width: 1800, height: 1130)
    try expect(WidgetBoard.keep(CGRect(x: -176, y: 565, width: 352, height: 176), inside: area).minX == 0 &&
               WidgetBoard.keep(CGRect(x: 900, y: -104, width: 352, height: 176), inside: area).minY == 0 &&
               WidgetBoard.keep(CGRect(x: 1700, y: 1100, width: 352, height: 176), inside: area) ==
                   CGRect(x: 1448, y: 954, width: 352, height: 176) &&
               WidgetBoard.keep(CGRect(x: 40, y: 60, width: 352, height: 176), inside: area).origin == CGPoint(x: 40, y: 60),
               "A widget that grows at the edge of the screen stays on it, and any other keeps its place")

    var suggestions = WidgetBoard()
    suggestions.add()
    let dials = suggestions.add()
    suggestions[dials].content = .network
    let following = suggestions.add()
    try expect(suggestions[dials].design == .dials && suggestions[following].design != .dials,
               "A previous metric hidden by the dials must not make the same widget a new suggestion")

    let mixedVersions = """
    {"selection":"second","items":[
        {"id":"main","options":{"enabled":true,"compact":true,"skin":"moon","content":"future","layout":"future"}},
        null, {"id":"broken","options":false},
        {"id":"second","options":{"enabled":true,"layout":"mix","skin":"future","channels":["network","future",42,"cpu"]}},
        {"id":"second","options":{"enabled":false}},
        {"id":"third","options":{"floating":true,"content":"disk","skin":"walnut","layout":"strip"}}
    ]}
    """
    prefs.set(Data(mixedVersions.utf8), forKey: "widgetBoard")
    let repaired = WidgetBoard.restore(from: prefs)
    try expect(repaired.items.map(\.id) == ["main", "second", "third"] && repaired.selection == "second" &&
               repaired["main"] == WidgetOptions(enabled: true, compact: true, skin: .moon) &&
               repaired["main"].design == .classic && repaired["second"].skin == .grove &&
               repaired["second"].metrics == [.network, .cpu] && repaired.needsNetwork(visible: ["second"]) &&
               repaired["third"] == WidgetOptions(floating: true, content: .disk, skin: .walnut, layout: .strip),
               "Keep independent panels, valid preferences and channel order across unknown or malformed settings")
    let pair = #"{"items":[{"id":"first","options":{"layout":"mix","channels":["network","future"]}}]}"#
    prefs.set(Data(pair.utf8), forKey: "widgetBoard")
    let fallback = WidgetBoard.restore(from: prefs)
    try expect(fallback.selection == "first" && fallback["first"].metrics == [.network, .cpu],
               "Select the first valid panel and keep a surviving tile when its partner is unknown")
    prefs.set(Data(#"{"items":[null,{"id":"","options":{}}]}"#.utf8), forKey: "widgetBoard")
    try expect(WidgetBoard.restore(from: prefs)["main"] == legacy, "Still migrate legacy options if no panel survives")

    var rects = [CGRect]()
    let frame = CGRect(x: -1440, y: 220, width: 1440, height: 740)
    for w in [176, 352, 352, 176, 176, 352] {
        let rect = WidgetBoard.place(size: CGSize(width: w, height: 176), in: frame, occupied: rects)
        try expect(frame.contains(rect) && !rects.contains(where: { $0.intersects(rect) }),
                   "Initial arrangement keeps the panels in bounds and separated")
        rects.append(rect)
    }

    let now = Date()
    func point(_ seconds: Int, _ load: Double?) -> MemoryPoint {
        var vm = vm_statistics64()
        vm.internal_page_count = 213000
        let data = MemoryReading(date: now.addingTimeInterval(-Double(seconds)), total: 16 << 30,
                                 pageSize: 16384, vm: vm, swap: nil, pressure: .normal)!
        return MemoryPoint(data, cpuBusy: load)
    }
    let old = point(500, nil)
    let decoded = try JSONDecoder().decode(MemoryPoint.self, from: JSONEncoder().encode(old))
    try expect(decoded.cpuBusy == nil, "Old history remains readable")
    let burst = (0..<12).map { point(330 + $0, 0.9) }
    try expect(WidgetReference(day: burst, now: now).cpu == nil, "Bursts of pressure samples are not a baseline")
    let prior = (1...6).map { point(301 * $0, Double($0) * 0.05) }
    let reference = WidgetReference(day: prior + [point(30, 1), point(86401, 1)], now: now)
    try expect(abs((reference.cpu?.median ?? 0) - 0.175) < 0.0001, "Ignore fresh and expired observations")
    let mixed = WidgetReference(day: (prior + [point(300, nil), point(901, 1.5)]).sorted { $0.date < $1.date }, now: now)
    try expect(mixed.cpu?.median == reference.cpu?.median && mixed.memory?.median == reference.memory?.median,
               "A later memory-only or invalid CPU reading cannot erase a valid CPU observation in its bucket")
    let highs = (0..<3).map { (now.addingTimeInterval(Double($0) * 5), 0.8) }
    let data = WidgetData(cpu: .init(user: 0.75, system: 0.05), cpuHistory: highs, memory: nil, memoryHistory: [],
                          disk: nil, diskHistory: [], battery: nil, hasBattery: false, chargeHistory: [],
                          network: TransferHistory(), mood: .calm, reference: reference)
    try expect(data.comparison(.cpu)?.high == true && data.notice != nil,
               "Three sustained readings can trigger a comparison without changing the global mood")
    func snapshot(_ samples: [(Date, Double)], memory: MemoryReading? = nil, mood: DachsMood = .calm) -> WidgetData {
        WidgetData(cpu: data.cpu, cpuHistory: samples, memory: memory, memoryHistory: [], disk: nil, diskHistory: [],
                   battery: nil, hasBattery: false, chargeHistory: [], network: TransferHistory(), mood: mood,
                   reference: reference)
    }
    let interrupted = [(now.addingTimeInterval(-180), 0.8)] + highs.suffix(2)
    try expect(snapshot(Array(highs.suffix(2))).notice == nil && snapshot(Array(interrupted)).notice == nil &&
               snapshot(highs, mood: .low).notice == nil, "A brief spike, sample gap or battery warning suppresses the notice")
    var vm = vm_statistics64()
    vm.internal_page_count = 500000
    let usage = MemoryReading(date: now, total: 16 << 30, pageSize: 16384, vm: vm, swap: nil, pressure: .normal)!
    let large = snapshot([], memory: usage)
    try expect(large.comparison(.memory)?.high == true &&
               large.comparison(.memory)?.baseline == Double(old.used) && large.notice != nil,
               "Compare memory in bytes against both the historical range and total installed RAM")
    let incomplete = WidgetReference(day: (1...6).map { point(301 * $0, nil) }, now: now)
    try expect(incomplete.cpu == nil && incomplete.memory != nil, "Older memory records never imply zero CPU load")
    mix.channels = [.summary, .memory, .memory, .network, .battery, .cpu, .disk]
    try expect(mix.metrics == [.memory, .network, .battery, .cpu], "Ignore duplicates, summary and extra tiles")
}
