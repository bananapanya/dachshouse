import Foundation

/// Simulators and Ollama models: what is listed, what is left out, and that none of it can be moved to the Trash.
@MainActor func checkToolStorage(in folder: URL) throws {
    var home = folder.appendingPathComponent("Home")
    func url(_ path: String) -> URL { home.appendingPathComponent(path) }
    func write(_ path: String, _ data: Data) throws {
        try fm.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url(path))
    }
    func read(_ booted: Set<String>? = []) -> ToolStorage {
        ToolStorage.read(Layout(home: home, roots: [], temp: folder.appendingPathComponent("Temp")), booted: { booted })
    }
    let devices = "Library/Developer/CoreSimulator/Devices/"
    try expect(read().isEmpty, "A Mac without simulators or Ollama shows nothing")
    try fm.createDirectory(at: url(devices), withIntermediateDirectories: true)
    try fm.createDirectory(at: url(".ollama/models/manifests"), withIntermediateDirectories: true)
    try expect(read().isEmpty, "Empty tool folders show nothing")

    // Simulators
    let ids = (0..<5).map { "0000000\($0)-AAAA-4AAA-8AAA-AAAAAAAAAAAA" }
    func device(_ id: String, _ size: Int, _ extra: [String: Any] = [:]) throws {
        var info: [String: Any] = ["UDID": id, "name": "Phone " + id.prefix(8), "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-18-2", "isDeleted": false, "state": 3]
        info.merge(extra) { $1 }
        try write(devices + id + "/device.plist", PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
        try write(devices + id + "/data/app.bin", Data(repeating: 1, count: size))
    }
    let used = Date(timeIntervalSince1970: 1_700_000_000)
    try device(ids[0], 200_000)
    try device(ids[1], 900_000, ["lastUsedAt": used])
    try device(ids[2], 500_000, ["UDID": ids[0]])
    try device(ids[3], 100_000, ["isDeleted": true])
    try write(devices + "device_set.plist", Data("x".utf8))
    try write(devices + "Backup/device.plist", Data("x".utf8))
    try fm.createSymbolicLink(at: url(devices + ids[4]), withDestinationURL: url(devices + ids[1]))
    var found = read([ids[1]])
    var rows = found.simulators?.rows ?? []
    try expect(rows.map(\.id) == [ids[1], ids[2], ids[0]] && found.models == nil,
               "List simulators by size; leave out deleted ones, links and other folders")
    try expect(rows[0].lastUsed == used && rows[0].runtime == "iOS 18.2" && rows[0].size.bytes >= 900_000 && rows[2].lastUsed == nil,
               "Show the runtime, last use and size on disk")
    try expect(rows[0].running == true && rows[0].command == nil, "No delete command for a simulator that is running")
    try expect(rows[1].name == nil && rows[1].command == nil, "A record for another device gives neither a name nor a command")
    try expect(rows[2].running == false && rows[2].command == "xcrun simctl delete " + ids[0],
               "The recorded state is not proof that a simulator runs")
    try expect(read(nil).simulators?.rows.allSatisfy { $0.running == nil && $0.command == nil } == true, "Unknown activity counts as in use")
    try expect(ToolStorage.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2" &&
               ToolStorage.runtimeName("com.apple.CoreSimulator.SimRuntime.xrOS-2-0") == "visionOS 2.0", "Read a version without its device suffix")
    try expect(ToolStorage.deviceID(in: "launchd_sim\0/x/CoreSimulator/Devices/\(ids[1])/data/var/run/launchd_bootstrap.plist") == ids[1] &&
               ToolStorage.deviceID(in: "launchd_sim /x/Devices/short") == nil, "Find the simulator a launchd belongs to")
    for bad in ["", "all", ids[0].lowercased(), ids[0] + "\n", ids[0] + " all"] { try expect(!ToolStorage.uuid(bad), "Not a device ID: \(bad)") }

    // Ollama
    func digest(_ n: Int) -> String { String(repeating: "\(n)", count: 64) }
    func blob(_ n: Int, _ size: Int) throws { try write(".ollama/models/blobs/sha256-" + digest(n), Data(repeating: 1, count: size)) }
    func manifest(_ path: String, _ layers: [Int]) throws {
        let json: [String: Any] = ["schemaVersion": 2, "config": ["digest": "sha256:" + digest(9), "size": 10],
                                   "layers": layers.map { ["digest": "sha256:" + digest($0), "size": 1] }]
        try write(".ollama/models/manifests/" + path, JSONSerialization.data(withJSONObject: json))
    }
    try blob(1, 4_000_000); try blob(2, 1_000_000); try blob(3, 2_000_000); try blob(9, 100)
    try blob(7, 3_000_000) // No model uses it.
    try manifest("registry.ollama.ai/library/sample/latest", [1, 2])
    try manifest("registry.ollama.ai/library/solo/7b", [3])
    try write(".ollama/models/manifests/registry.ollama.ai/library/solo/.DS_Store", Data("x".utf8))
    func models() -> ToolStorage.Models? { read().models }
    func model(_ name: String) -> ToolStorage.Model? { models()?.rows.first { $0.name == name } }
    try expect(models()?.rows.map(\.name) == ["sample:latest", "solo:7b"] && model("sample:latest")?.command == "ollama rm sample:latest",
               "List models by size under the names Ollama uses")
    try expect(models()?.rows.contains(where: \.shared) == false && models()?.total.partial == false, "A tiny common file is not worth a note")
    try manifest("example.com/team/sample/tuned", [1, 3])
    let all = models()!
    let sum = all.rows.reduce(0) { $0 + $1.size.bytes }
    try expect(all.total.bytes >= 7_000_000 && all.total.bytes < 7_200_000 && sum > all.total.bytes + 5_900_000,
               "Count a file several models share once, and leave out files no model lists")
    try expect(model("sample:latest")?.shared == true && (1_000_000..<1_100_000).contains(model("sample:latest")?.exclusive?.bytes ?? 0) &&
               model("example.com/team/sample:tuned")?.command == "ollama rm example.com/team/sample:tuned", "Say what only one model uses")
    try manifest("registry.ollama.ai/library/missing/latest", [5])
    try expect(model("missing:latest")?.size.text.hasSuffix("+") == true && models()?.total.partial == true, "A missing file makes the size a minimum")
    try write(".ollama/models/manifests/registry.ollama.ai/library/broken/latest",
              Data(#"{"layers":[{"digest":"sha256:../../../../etc/hosts"}]}"#.utf8))
    try expect(model("broken:latest")?.size.text == "확인 불가" && model("sample:latest")?.exclusive == nil,
               "An unreadable model is not 0 bytes, and others may share its files")
    for bad in ["", "a", "-rf:x", "a:-f", "a b:c", "a:b;ls", "a:$(x)", "a:b\n", "../a:b", "a//b:c", "a:b:c", "h/n/m/x/y:t"] {
        try expect(!ToolStorage.modelName(bad), "Never put this in a command: \(bad)")
    }

    // Links and folders that cannot be read
    let real = home
    home = folder.appendingPathComponent("Linked")
    try fm.createDirectory(at: url(".ollama"), withIntermediateDirectories: true)
    try fm.createDirectory(at: url("Library/Developer/CoreSimulator"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: url(".ollama/models"), withDestinationURL: real.appendingPathComponent(".ollama/models"))
    try fm.createSymbolicLink(at: url("Library/Developer/CoreSimulator/Devices"), withDestinationURL: real.appendingPathComponent(devices))
    found = read()
    try expect(found.simulators?.readable == false && found.models?.readable == false && found.simulators?.rows.isEmpty == true &&
               found.models?.rows.isEmpty == true && found.total.text == "확인 불가", "Do not follow a linked folder, and do not call it empty")

    // Display only
    home = real
    let layout = Layout(home: home, roots: [], temp: folder.appendingPathComponent("Temp"))
    rows = read().simulators?.rows ?? []
    let targets = (layout.devRules() + layout.aiRules()).map(\.url.path)
    try expect(!targets.contains { $0.contains("CoreSimulator") || $0.contains(".ollama") }, "No cleaning rule covers simulators or models")
    let forged = [rows[0].folder, layout.ollama].compactMap {
        Rule(url: $0, title: "x", owner: "x", kind: .cache, origin: .dev, group: "x").item()
    }
    var moves = 0
    _ = layout.moveToTrash(forged) { _ in moves += 1 }
    try expect(forged.count == 2 && moves == 0, "Even a forged selection is refused before the move")
}
