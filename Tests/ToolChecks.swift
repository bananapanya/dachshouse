import AppKit

/// Transfer per app, open ports, sleep requests and the counters behind them.
@MainActor func checkTools(in folder: URL) throws {
    // Transfer per app
    let first = TrafficSnapshot.parse("""
    ,bytes_in,bytes_out,
    Safe, Browser.40,900,90,
    tcp4 10.0.0.2:5000<->1.1.1.1:443,700,70,
    tcp4 10.0.0.2:5001<->1.1.1.1:443,200,20,
    helper.41,50,5,
    udp4 *:5353<->*:*,30,3,
    udp4 *:5353<->*:*,20,2,
    """)
    try expect(first.names == [40: "Safe, Browser", 41: "helper"] && first.flows.count == 3 &&
               first.flows.values.filter { $0.pid == 41 } == [FlowBytes(pid: 41, down: 50, up: 5)],
               "Read connections by process and add up the ones that share a label")
    let second = TrafficSnapshot.parse("""
    Safe, Browser.40,1300,130,
    tcp4 10.0.0.2:5000<->1.1.1.1:443,1000,100,
    tcp4 10.0.0.2:5002<->1.1.1.1:443,300,30,
    helper.41,50,5,
    udp4 *:5353<->*:*,50,5,
    """)
    try expect(TrafficSnapshot.parse("nonsense\n,,\nno numbers here,a,b,").flows.isEmpty, "Unknown output counts nothing")
    let now = Date()
    func owner(_ pid: pid_t) -> TrafficOwner { TrafficOwner(id: "\(pid)", name: "\(pid)", url: nil) }
    var traffic = AppTraffic()
    traffic.observe(first, time: 10, date: now, owner: owner)
    try expect(traffic.rows.isEmpty && traffic.since == now, "Bytes moved before the page opened are not counted")
    traffic.observe(second, time: 12, date: now, owner: owner)
    try expect(traffic.rows.count == 1 && traffic.rows[0].received == 600 && traffic.rows[0].sent == 60 && traffic.rows[0].down == 300,
               "Count an open connection's growth and all of a new one; a closed one takes nothing away")
    traffic.observe(second, time: 14, date: now, owner: owner)
    try expect(traffic.rows[0].down == 0 && traffic.rows[0].received == 600, "An idle interval has no speed but keeps its total")
    traffic.pause()
    traffic.observe(first, time: 16, date: now, owner: owner)
    try expect(traffic.rows[0].received == 600, "Traffic while the page was hidden is not added")
    traffic.observe(nil, time: 18, date: now, owner: owner)
    try expect(traffic.failed && traffic.rows[0].received == 600, "A failed reading is reported and keeps the totals")

    // Interface counters
    func change(_ old: UInt64, _ new: UInt64) -> Double? {
        TransferCounters.change(["en0": .init(down: new, up: 0)], from: ["en0": .init(down: old, up: 0)])?.down
    }
    try expect(change(4_294_967_000, 704) == 1000 && change(100, 400) == 300, "Continue across a 32-bit counter wrap")
    try expect(change(9_000_000, 10) == nil && change(9_000_000_000, 10) == nil, "A reset link starts a new interval")

    // Ports
    let sockets = ListeningPort.parse("p70\ncnode\nf20\nn127.0.0.1:3000\nf21\nn[::1]:3000\np71\ncpostgres\nn*:5432\nn127.0.0.1:5432\nnbroken\n")
    try expect(sockets.map(\.port) == [3000, 5432] && sockets.map(\.exposed) == [false, true] && sockets.map(\.pid) == [70, 71],
               "One row per process and port, marked when other devices can reach it")
    let bound = ListeningPort.parse("p80\ncvite\nn192.0.2.7:3000\nn192.0.2.7:4000\nn127.0.0.1:4000\nn[fe80::1]:5000\nn*:6000\n")
    try expect(sockets.allSatisfy { $0.host == "localhost" } && bound.map(\.host) == ["192.0.2.7", "localhost", "localhost", "localhost"] && bound.allSatisfy(\.exposed),
               "Open a server on one network address there, because localhost does not answer")
    try expect(ListeningPort.stoppable("/opt/homebrew/bin/node") && ListeningPort.stoppable("/Users/me/bin/server") &&
               ![nil, "node", "/usr/libexec/rapportd", "/System/Library/x", "/Applications/A.app/Contents/MacOS/A"].contains(where: ListeningPort.stoppable),
               "Only command line servers can be stopped here; apps, system services and unknown paths cannot")
    let python = "/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
    try expect(ListeningPort.stoppable("/Library/Developer/CommandLineTools/Library/Frameworks" + python) &&
               ListeningPort.stoppable("/Applications/Xcode.app/Contents/Developer/Library/Frameworks" + python) &&
               !ListeningPort.stoppable("/Applications/Editor.app/Contents/Frameworks" + python) &&
               !ListeningPort.stoppable("/Applications/Xcode.app/Contents/MacOS/Xcode"),
               "python3 is a command line server even though it runs from a bundle; one inside another app is not")
    func row(start: UInt64 = 1, port: Int = 3000, path: String? = "/opt/homebrew/bin/node") -> ListeningPort {
        ListeningPort(socket: .init(pid: 70, port: port, command: "node", exposed: false), process: .init(pid: 70, start: start), path: path, folder: nil)
    }
    var signals = 0
    func stop(_ target: ListeningPort, _ readings: [[ListeningPort]?]) -> ListeningPort.StopResult {
        var left = readings
        signals = 0
        return ListeningPort.stop(target, current: { left.count > 1 ? left.removeFirst() : left[0] }, signal: { _ in signals += 1; return true }, wait: {})
    }
    try expect(stop(row(), [[row()], [row()], []]) == .stopped && signals == 1, "Ask once and wait for the port to close")
    try expect(stop(row(), [[row(start: 2)]]) == .changed && signals == 0, "Never signal a reused process ID")
    try expect(stop(row(), [[row(path: "/opt/homebrew/bin/ruby")]]) == .changed && stop(row(), [nil]) == .changed && signals == 0,
               "Never signal a process that cannot be confirmed")
    try expect(stop(row(path: "/usr/sbin/cupsd"), [[row(path: "/usr/sbin/cupsd")]]) == .refused && signals == 0, "System services are left alone")
    try expect(stop(row(), [[row()]]) == .stillOpen && signals == 1, "Report a port that stays open and do not force it")

    // Sleep requests under their older names
    let requests = SleepRequest.parsed([60: [["AssertType": "NoIdleSleepAssertion", "AssertLevel": 255]],
                                        61: [["AssertType": "NoDisplaySleepAssertion", "AssertLevel": 255]],
                                        62: [["AssertType": "UserIsActive", "AssertLevel": 255]]])
    try expect(requests.count == 2 && requests.first { $0.pid == 60 }?.title == "잠자기 방지" && requests.first { $0.pid == 61 }?.title == "화면 꺼짐 방지",
               "Include older sleep requests and leave out other power assertions")

    // Measurements
    let id = "DachsHouse.ToolChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let monitor = MemoryMonitor(preferences: prefs)
    func ticks(_ busy: UInt32, _ idle: UInt32) -> CPUTicks { CPUTicks(user: busy, system: 0, idle: idle, nice: 0) }
    monitor.updateCPU(ticks(0, 0), uptime: 100)
    monitor.updateCPU(ticks(25, 75), uptime: 101)
    monitor.updateCPU(ticks(26, 75), uptime: 101.1)
    try expect(monitor.cpu?.busy == 0.25, "Two readings in a row do not turn one tick into 100%")
    monitor.updateCPU(ticks(75, 125), uptime: 102)
    try expect(monitor.cpu?.busy == 0.5, "The next interval starts at the last reading that counted")

    var log = Diagnostics()
    func swap(_ minutes: Int, _ megabytes: UInt64) -> MemoryPoint {
        var value = xsw_usage()
        value.xsu_used = megabytes << 20
        return MemoryPoint(MemoryReading(date: now.addingTimeInterval(Double(minutes) * 60), total: 8 << 30, pageSize: 4096,
                                         vm: vm_statistics64(), swap: value, pressure: .normal)!)
    }
    for i in 0...5 { _ = log.observe(swap(i, UInt64(i) * 120), groups: nil, allApps: false, cpu: [:], busy: nil) }
    try expect(log.events.filter { $0.title.contains("스왑") }.count == 1, "Notice swap that grows steadily over a few minutes")
    log = Diagnostics()
    for i in 0...30 { _ = log.observe(swap(i, UInt64(i) * 20), groups: nil, allApps: false, cpu: [:], busy: nil) }
    try expect(log.events.isEmpty, "Slow swap growth over half an hour is not a surge")
    func surges(_ readings: [(Double, UInt64)]) -> Int {
        var log = Diagnostics()
        for (minutes, megabytes) in readings {
            var value = xsw_usage()
            value.xsu_used = megabytes << 20
            _ = log.observe(MemoryPoint(MemoryReading(date: now.addingTimeInterval(minutes * 60), total: 8 << 30, pageSize: 4096,
                                                     vm: vm_statistics64(), swap: value, pressure: .normal)!), groups: nil, allApps: false, cpu: [:], busy: nil)
        }
        return log.events.count
    }
    try expect(surges([(0, 0), (5.5, 0), (11, 1024)]) == 1, "Readings a little over five minutes apart still show a surge")
    let late: [(Double, UInt64)] = (0...56).map { i in (Double(i) / 4, UInt64(max(0, i - 37) * 60)) }
    try expect(surges(late) == 2, "A surge can begin anywhere in the ten minutes")
    try expect(surges([(0, 2048), (5, 100), (10, 700)]) == 1 && surges([(0, 0), (11, 1024)]) == 0, "Growth after a drop counts, growth over an unknown gap does not")
}

/// Large files, and what the file rules rely on: open files, stored spelling and current app versions.
@MainActor func checkFileTools(in base: URL) async throws {
    func url(_ path: String) -> URL { base.appendingPathComponent(path) }
    func write(_ path: String, _ size: Int, days: Double = 3) throws {
        try fm.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 9, count: size).write(to: url(path))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86400)], ofItemAtPath: url(path).path)
    }
    let layout = Layout(home: base, roots: [url("Apps")], temp: url("Temp"))

    // Large files
    try write("Docs/영상.mov", 3_000_000)
    try write("Docs/sub/disk.dmg", 2_000_000)
    try write("Docs/small.txt", 200_000)
    try write("Docs/linked.bin", 3_000_000)
    try fm.linkItem(at: url("Docs/linked.bin"), to: url("Docs/linked again.bin"))
    try write("Docs/repo/data.bin", 3_000_000)
    try fm.createDirectory(at: url("Docs/repo/.git"), withIntermediateDirectories: true)
    fm.createFile(atPath: url("Docs/virtual.raw").path, contents: nil)
    let sparse = try FileHandle(forWritingTo: url("Docs/virtual.raw"))
    try sparse.truncate(atOffset: 50_000_000)
    try sparse.close()
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86400)], ofItemAtPath: url("Docs/virtual.raw").path)
    var settings = TidySettings()
    settings.largeMinimum = 1_000_000
    let roots = [url("Docs")]
    let groups = layout.tidyGroups(.large, roots: roots, settings: settings)
    try expect(groups.flatMap(\.files).map(\.name) == ["영상.mov", "disk.dmg"],
               "Find large files, largest first; small files, hard links, repositories and mostly empty disk images stay out")
    let sample = groups[0].files[0]
    let cloud = TidyFile(url: sample.url, stamp: sample.stamp, size: 9_000_000, dataless: true, allocated: 9_000_000, root: sample.root)
    try expect(Layout.largeFiles([cloud], minimum: 1).isEmpty, "Files kept only in iCloud free nothing")
    let items = groups.map { TidyItem(file: $0.files[0], check: .large(minimum: settings.largeMinimum), action: .trash) }
    try write("Docs/영상.mov", 3_100_000, days: 2)
    var binned = [String]()
    let report = layout.applyTidy(items, settings: settings, roots: roots) { binned.append($0.lastPathComponent) }
    try expect(binned == ["disk.dmg"] && report.failed.count == 1, "A large file that changed after the scan stays")
    let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
    var older = saved
    older["largeMinimum"] = nil
    older["largeOrder"] = "no such order"
    let reread = try JSONDecoder().decode(TidySettings.self, from: JSONSerialization.data(withJSONObject: older))
    try expect(reread.largeMinimum == 500_000_000 && reread.largeOrder == .size && reread.rules == settings.rules, "Settings saved before large files still load")
    func large(_ name: String, _ size: Int64, _ used: Date?) -> TidyGroup {
        let file = TidyFile(url: URL(fileURLWithPath: "/tmp/" + name), stamp: Stamp(info: stat()), size: size, dataless: false, used: used, root: URL(fileURLWithPath: "/tmp"))
        return TidyGroup(id: file.id, title: name, files: [file])
    }
    let old = Date(timeIntervalSince1970: 1000)
    let sizes = [large("big", 9, Date()), large("old", 5, old), large("never", 1, nil), large("older-small", 2, old)]
    try expect(LargeOrder.unused.arrange(sizes).map(\.title) == ["never", "old", "older-small", "big"] &&
               LargeOrder.size.arrange(sizes.reversed()).map(\.title) == ["big", "old", "older-small", "never"],
               "Unused files come first by when they were opened, then by size")
    let id = "DachsHouse.FileToolChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let model = HouseModel(preferences: prefs)
    model.tidyGroups[.large] = groups
    _ = model.finishTidy(TidyReport(trashed: [items[1].id]), auto: false)
    try expect(model.tidyGroups[.large]?.map(\.title) == ["영상.mov"], "The other large files stay in the list")

    // Open files, as seen by an app started from Finder
    let locale = ["LANG", "LC_ALL", "LC_CTYPE"].map { (name: String) in (name, getenv(name).map { String(cString: $0) }) }
    for (name, _) in locale { unsetenv(name) }
    defer { for (name, value) in locale { if let value { setenv(name, value, 1) } } }
    let names = ["보고서 최종.txt", "회의록.txt".decomposedStringWithCanonicalMapping, "back\\slash.txt", "닫힘.txt"]
    for name in names { try write("Open/" + name, 10) }
    let handles = try names.dropLast().map { try FileHandle(forReadingFrom: url("Open/" + $0)) }
    let paths = names.map { url("Open/" + $0).path }
    // The filler pushes the batch past the size at which one pipe would fill up while the other is read.
    let gone = (0..<900).map { url("Open/없는 파일 \($0)").path }
    let open = Layout.openFiles(paths + gone)
    try expect(open.isSuperset(of: paths.dropLast()) && !open.contains(paths[3]) && open.isSuperset(of: gone),
               "Korean and escaped names count as open without a locale; a closed file does not")
    for handle in handles { try handle.close() }

    // Folders that exist with another capitalization
    try fm.createDirectory(at: url("Inbox/PDF"), withIntermediateDirectories: true)
    try write("Inbox/a.pdf", 5000)
    let insensitive = fm.fileExists(atPath: url("Inbox/pdf").path)
    try expect(diskSpelling(url("Inbox/pdf/새 폴더")).path == url(insensitive ? "Inbox/PDF/새 폴더" : "Inbox/pdf/새 폴더").path &&
               diskSpelling(URL(fileURLWithPath: "/")).path == "/", "Existing folders keep their stored spelling, missing ones the given one")
    try fm.createSymbolicLink(at: url("Alias"), withDestinationURL: url("Inbox"))
    try expect(diskSpelling(url("Alias")).path == url("Alias").path, "Links are not followed")
    var sorting = TidySettings()
    sorting.sortTargets = [url("Inbox").path]
    sorting.rules = [SortRule(name: "PDF", conditions: [RuleCondition(.ext, .is, "pdf")], folder: "pdf")]
    let sorted = layout.tidyGroups(.sort, roots: [url("Inbox")], settings: sorting)
    let moves = sorted.flatMap { group in group.files.map { TidyItem(file: $0, check: .sort(destination: group.destination!), action: .move(group.destination!)) } }
    let moved = layout.applyTidy(moves, settings: sorting, roots: [url("Inbox")])
    try expect(moved.failed.isEmpty && moved.moved.count == 1 && fm.fileExists(atPath: url("Inbox/PDF/a.pdf").path),
               "Sort into an existing folder that differs only by case")

    // An app updated while DachsHouse is running
    func install(_ version: String) throws {
        let info = ["CFBundleIdentifier": "org.dachshouse.Updated", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version]
        let file = url("Apps/Updated.app/Contents/Info.plist")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file)
    }
    try install("1.0")
    let before = layout.inventory().map(\.version)
    try install("2.0")
    try expect(before == ["1.0"] && layout.inventory().map(\.version) == ["2.0"], "Show the version on disk, not the one read first")
}
