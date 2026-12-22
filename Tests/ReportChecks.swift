import Foundation

/// Crash and resource reports macOS leaves behind.
@MainActor func checkReports(in base: URL) throws {
    let user = base.appendingPathComponent("User"), system = base.appendingPathComponent("System")
    let editor = base.appendingPathComponent("Apps/Editor.app")
    for folder in [user.appendingPathComponent("Retired"), system, editor] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let stamp = DateFormatter()
    stamp.locale = Locale(identifier: "en_US_POSIX")
    stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let now = stamp.date(from: "2026-12-20 12:00:00")!
    func time(_ minutes: Double) -> String {
        let zone = DateFormatter()
        zone.locale = Locale(identifier: "en_US_POSIX")
        zone.dateFormat = "yyyy-MM-dd HH:mm:ss.'00' Z"
        return zone.string(from: now.addingTimeInterval(-minutes * 60))
    }
    func crash(_ file: String, _ path: String, _ minutes: Double, type: String = "309", bundle: String? = nil, coalition: String? = nil,
               simulated: Bool = false, in folder: URL? = nil) throws {
        let process = (path as NSString).lastPathComponent
        var head: [String: Any] = ["bug_type": type, "timestamp": time(minutes), "app_name": process, "app_version": "2.1"]
        head["bundleID"] = bundle
        if simulated { head["is_simulated"] = 1 }
        var body: [String: Any] = ["procPath": path, "procName": process]
        body["coalitionName"] = coalition
        let text = try [head, body].map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try Data(text.utf8).write(to: (folder ?? user).appendingPathComponent(file))
    }
    func resource(_ file: String, _ event: String, _ rows: String) throws {
        let text = "Date/Time:        \(time(400))\nEnd time:         \(time(300))\nCommand:          tool\nPath:             /opt/homebrew/*/tool\n" +
            "Resource Coalition: \"test.editor\"(12)\n\nEvent:            \(event)\n\(rows)\n\nPath:  /later/sample\n"
        try Data(text.utf8).write(to: system.appendingPathComponent(file))
    }
    try crash("a1.ips", "/Users/USER/*/Editor.app/Contents/MacOS/Editor", 5, bundle: "test.editor", coalition: "test.editor")
    try crash("a2.ips", "/Users/USER/*/Editor.app/Contents/MacOS/Editor", 9, bundle: "test.editor", in: user.appendingPathComponent("Retired"))
    try crash("a3.ips", "/Users/USER/*/Editor.app/Contents/MacOS/Editor", 120, bundle: "test.editor")
    try crash("part.ips", "/Users/USER/*/Editor.app/Contents/PlugIns/Share.appex/Contents/MacOS/Share", 30, bundle: "test.editor", coalition: "test.editor")
    try crash("fault.ips", "/Users/USER/*/Editor.app/Contents/MacOS/Editor", 3, bundle: "test.editor", simulated: true)
    try crash("old.ips", "/Users/USER/*/Editor.app/Contents/MacOS/Editor", 60 * 24 * 40, bundle: "test.editor")
    try crash("jetsam.ips", "/x", 4, type: "298")
    try crash("panic-full.panic", "", 50, type: "210")
    let info: NSDictionary = ["CFBundleExecutable": "Editor", "CFBundleIdentifier": "test.editor"]
    try fm.createDirectory(at: editor.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try info.write(to: editor.appendingPathComponent("Contents/Info.plist"))
    try Data().write(to: editor.appendingPathComponent("Contents/MacOS/Editor"))
    try crash("backend.ips", "/Users/USER/*/Editor.app/Contents/MacOS/backend", 200, bundle: "test.editor")
    try crash("compiler.ips", "/Applications/Xcode.app/Contents/Developer/usr/bin/compiler", 20, coalition: "test.editor")
    try Data("not a report".utf8).write(to: user.appendingPathComponent("broken.ips"))
    try Data("note".utf8).write(to: user.appendingPathComponent("notes.txt"))
    try resource("w.diag", "disk writes", "Action taken:     none\nWrites:           8589.94 MB of file backed memory dirtied over 409 seconds (20.99 MB per second average), exceeding limit of 99.42 KB per second over 86400 seconds\nWrites limit:     8589.93 MB")
    try resource("g.diag", "disk writes", "Writes:           34.36 GB of file backed memory dirtied over 60225 seconds (570.52 KB per second average), exceeding limit of 397.68 KB per second over 86400 seconds")
    try resource("c.diag", "cpu usage", "Action taken:     Process killed\nCPU:              90 seconds cpu time over 126 seconds (71% cpu average), exceeding limit of 50% cpu over 180 seconds")
    try resource("odd.diag", "cpu usage", "Action taken:     none\nCPU:              changed format")
    try resource("new.diag", "something new", "")
    try Data([0, 1]).write(to: system.appendingPathComponent("shutdown_stall_2026-12-19-201215_host-name.shutdownStall"))

    let list = ReportList.read([user, system, base.appendingPathComponent("Missing")], now: now, resolve: { $0 == "test.editor" ? editor : nil })
    func report(_ file: String) -> MacReport? { list.reports.first { $0.file.lastPathComponent == file } }
    try expect(list.reports.count == 12 && list.unreadable == 1 && list.deniedFolders == 0,
               "Read crashes, resource reports and shutdown delays; count a broken one and treat a missing folder as empty")
    try expect(["fault.ips", "old.ips", "jetsam.ips", "new.diag"].allSatisfy { report($0) == nil },
               "Leave out faults the app survived, reports older than 30 days and unknown types")
    try expect(report("a1.ips")?.app == editor && report("a1.ips")?.component == nil && report("a1.ips")?.launcher == nil && report("a2.ips") != nil,
               "Find the installed app behind a hidden user path, including reports already sent to Apple")
    try expect(report("part.ips")?.name == "Editor" && report("part.ips")?.component == "Share" &&
               report("part.ips")?.label != report("a1.ips")?.label, "A stopped extension is not reported as the app quitting")
    try expect(report("backend.ips")?.component == "backend" && report("a1.ips")?.bundle == "test.editor", "A helper next to the main program is not the app")
    try expect(report("compiler.ips")?.section == .other && report("compiler.ips")?.name == "compiler" && report("compiler.ips")?.launcher == "Editor",
               "A tool inside Xcode is listed as itself, with the app that ran it")
    try expect(report("w.diag")?.kind == .disk && report("w.diag")?.detail == "6분 49초 동안 " + diskText(8_589_940_000) + " 기록" &&
               report("g.diag")?.detail == "16시간 43분 동안 " + diskText(34_360_000_000) + " 기록",
               "Read how much was written and for how long")
    try expect(report("c.diag")?.detail == "2분 6초 동안 코어 한 개 기준 평균 71% · macOS가 종료함" && report("odd.diag")?.detail == "",
               "Read CPU load, and leave the number out when its format is unknown")
    try expect(list.reports.filter { $0.section == .mac }.allSatisfy { $0.name == "Mac" && $0.detail.isEmpty } &&
               Set(list.reports.filter { $0.section == .mac }.map(\.kind)) == [.panic, .shutdown], "Restarts and slow shutdowns belong to the Mac")

    let groups = list.groups([.app])
    try expect(groups.count == 1 && groups[0].reports.count == 5 && groups[0].latest.id == report("a1.ips")?.id &&
               groups[0].summary.contains("3회"), "Group an app's reports, newest first")
    // Same second, name and kind would otherwise give the timeline duplicate row IDs.
    let rows = ActivityRow.timeline(memory: [], power: [], disk: [], events: [], reports: list.reports, now: now)
    try expect(Set(rows.map(\.id)).count == rows.count && rows.filter { $0.title.hasPrefix("Editor") }.count == 4 && rows[0].detail.hasPrefix("2회"),
               "Join repeated crashes into one row and keep separate ones apart")
    try expect(ActivityRow.timeline(memory: [], power: [], disk: [], events: [], reports: list.reports, now: now, scope: .latest).isEmpty,
               "App names from reports never reach widgets")
    try expect(ActivityRow.timeline(memory: [], power: [], disk: [], events: [], reports: list.reports, now: now, scope: .history(hours: 24, category: .sleep)).isEmpty,
               "Reports follow the activity filter")

    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: system.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: system.path) }
    let notes = [ReportList.note(nil), ReportList.note(ReportList()), ReportList.note(list), ReportList.note(ReportList(deniedFolders: 1))]
    try expect(Set(notes).count == 4 && notes[2].contains("이전 오류") && notes[3].contains("읽지 못한"),
               "An empty hour does not claim that there are no reports at all")
    let limited = ReportList.read([user, system], now: now, resolve: { _ in nil })
    try expect(limited.deniedFolders == 1 && !limited.reports.isEmpty, "Say so when a report folder cannot be read")
}
