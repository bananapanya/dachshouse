import AppKit
import Foundation

struct TestFailure: Error { let message: String }
func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure(message: message) }
}
@main struct Checks {
    static func main() async throws {
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("DachsHouse-Checks-" + UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        func url(_ path: String) -> URL { base.appendingPathComponent(path) }
        func write(_ path: String, _ content: Data = Data(repeating: 100, count: 8192)) throws {
            let u = url(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: u)
        }
        let appID = "org.dachshouse.Fixture" + UUID().uuidString
        let meta: [String: String] = ["CFBundleIdentifier": appID, "CFBundleName":"Sample", "CFBundleVersion":"1",
                                       "CFBundleShortVersionString":"1.5", "CFBundlePackageType":"APPL"]
        let plist = try PropertyListSerialization.data(fromPropertyList: meta, format: .xml, options: 0)
        try write("Apps/Tools/Sample.app/Contents/Info.plist", plist)
        let l = Layout(home: base, roots: [url("Apps")], temp: url("Temp"))
        let apps = l.inventory()
        try expect(apps.count == 1 && apps[0].version == "1.5", "Nested installation discovery")
        // macOS keeps Safari in /Applications as a link with the hidden flag set.
        for name in ["Seen/Flagged.app", "Seen/.Dotted.app", "Seen/Closet/Inside.app", "Seen/.cache/Inside.app", "Elsewhere/Linked.app"] {
            try write(name + "/Contents/Info.plist", plist)
        }
        try fm.createSymbolicLink(at: url("Seen/Linked.app"), withDestinationURL: url("Elsewhere/Linked.app"))
        for name in ["Seen/Linked.app", "Seen/Flagged.app", "Seen/Closet"] {
            try expect(lchflags(url(name).path, UInt32(UF_HIDDEN)) == 0, "Set the hidden flag on " + name)
        }
        // Finder leaves dot files in every folder it has shown. Skipping at a file drops the folder read after it.
        for folder in ["Seen/", "Seen/Shelf/"] {
            for name in [".DS_Store", ".localized", ".a", ".b", ".c", ".d"] { try write(folder + name) }
        }
        for box in ["One", "Two", "Three"] { try write("Seen/Shelf/" + box + "/Kept" + box + ".app/Contents/Info.plist", plist) }
        let hiddenApps = Layout(home: base, roots: [url("Seen")], temp: url("Temp")).inventory()
        try expect(hiddenApps.map(\.url.lastPathComponent).sorted() == ["Flagged.app", "KeptOne.app", "KeptThree.app", "KeptTwo.app", "Linked.app"],
                   "An app with the hidden flag is listed; dot names and the inside of hidden folders are not: " + hiddenApps.map(\.url.lastPathComponent).sorted().joined(separator: " "))
        try expect(hiddenApps.first { $0.url.lastPathComponent == "Linked.app" }?.protected == true, "An app listed through a link is never moved")
        let app = apps[0]
        try write("Library/Caches/" + appID + "/old")
        try write("Library/Caches/" + appID + "-other/keep")
        try write("Library/Preferences/" + appID + ".plist")
        let found = l.appRules(app, apps: apps).compactMap { $0.item() }
        try expect(Set(found.map(\.kind)) == Set([.app, .cache, .prefs]), "Exact bundle mapping")
        try expect(l.appRules(app, apps: [app, app]).count == 1, "Shared profile protection")
        func otherApp(_ bundle: String, name: String = "Another") -> MacApp {
            MacApp(url: url("Another/" + name + ".app"), name: name, bundle: bundle, version: "1",
                   modified: nil, protected: false, source: app.source)
        }
        try expect(l.appRules(app, apps: [app, otherApp(appID.uppercased())]).map(\.kind) == [.app],
                   "Bundle identifiers that differ only by case share the same data")
        var withHelper = app
        withHelper.embedded = [appID + ".Feature"]
        let helper = otherApp(appID + ".Feature")
        let helperPath = url("Library/Containers/" + helper.bundle).path
        try expect(l.appRules(withHelper, apps: [withHelper]).contains { $0.url.path == helperPath } &&
                   !l.appRules(withHelper, apps: [withHelper, helper]).contains { $0.url.path == helperPath },
                   "A separately installed helper retains its own data")
        let code = otherApp("example.unrelated", name: "Code")
        let editor = otherApp("com.microsoft.VSCode", name: "Visual Studio Code")
        let profile = url("Library/Application Support/Code").path
        try expect(!l.appRules(code, apps: [code, editor]).contains { $0.url.path == profile } &&
                   l.appRules(editor, apps: [code, editor]).contains { $0.url.path == profile },
                   "A display name cannot claim another application's known profile")
        let failed = l.moveToTrash(found) { _ in throw TestFailure(message: "Injected rejection") }
        try expect(failed.failed.count == found.count && failed.moved.isEmpty, "Failed app removal preserves its data")
        var attempted = [String]()
        let halfway = l.moveToTrash(found) { item in
            attempted.append(item.path)
            if item.pathExtension == "app" { throw TestFailure(message: "Injected rejection") }
        }
        try expect(attempted == [app.url.path] && halfway.moved.isEmpty && halfway.failed.count == found.count,
                   "When the app itself cannot be moved, its data is not even tried")
        // Permissions of an app being removed
        var resets = [String]()
        let recorder = PermissionReset { resets.append($0) }
        let body = found.filter { $0.kind == .app }
        _ = l.moveToTrash(body) { _ in }
        try expect(resets.isEmpty, "Permissions stay unless asked")
        let cleared = l.moveToTrash(body, permissions: recorder) { _ in try expect(resets == [appID], "Reset while the app is still in place") }
        try expect(resets == [appID] && cleared.moved.count == 1 && cleared.notes.first?.contains("초기화했습니다") == true, "Reset permissions along with the app")
        _ = l.moveToTrash(found.filter { $0.kind != .app }, permissions: recorder) { _ in }
        var outdated = body[0]
        outdated.stamp.inode += 1
        _ = l.moveToTrash([outdated], permissions: recorder) { _ in }
        try expect(resets == [appID], "Cleaning data alone or a changed app leaves permissions")
        var twin = l
        try write("Elsewhere/Sample.app/Contents/Info.plist", plist)
        twin.strayFinder = { [url("Elsewhere/Sample.app")] }
        let shared = twin.moveToTrash(body, permissions: recorder) { _ in }
        try expect(resets == [appID] && shared.notes.first?.contains("사본") == true, "Another copy keeps its permissions")
        let broken = l.moveToTrash(body, permissions: PermissionReset { _ in throw HouseError("거절") }) { _ in }
        try expect(broken.moved.count == 1 && broken.notes.first?.contains("거절") == true, "A failed reset is reported and does not block removal")
        for bad in ["", " ", "-x.y", "All", "a b.c", "com.example.app\n", "com.apple.Terminal", applicationID] {
            try expect(PermissionReset.arguments(bad) == nil, "Never pass \(bad) to tccutil")
        }
        try expect(PermissionReset.arguments("com.example.App-1")! == ["reset", "All", "com.example.App-1"], "Reset one app only")
        // Permissions of apps that are gone
        let store = l.permissionStores[0]
        if case .failed = l.stalePermissions(apps: apps) {} else { throw TestFailure(message: "A missing record is not an empty one") }
        func sql(_ text: String) throws {
            try fm.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = try runCommand(URL(fileURLWithPath: "/usr/bin/sqlite3"), [store.path, text])
            try expect(result.code == 0, "Fixture database: " + String(decoding: result.data, as: UTF8.self))
        }
        let lost = "net.lostvendor.Tool"
        try sql("CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER)")
        for (service, client, type) in [("Accessibility", lost, 0), ("PostEvent", lost, 0), ("Camera", lost, 0), ("Camera", appID, 0), ("Camera", appID + ".Helper", 0),
                                        ("Microphone", "org.dachshouse.sibling", 0), ("Camera", "com.apple.gone", 0), ("Ubiquity", "net.onlycloud.app", 0),
                                        ("SystemPolicyAllFiles", url("gone/tool").path, 1), ("SystemPolicyAllFiles", "/bin/ls", 1), ("SystemPolicyAllFiles", "/Volumes/Unplugged/tool", 1)] {
            try sql("INSERT INTO access VALUES ('kTCCService\(service)', '\(client)', \(type), 2)")
        }
        let stale = l.stalePermissions(apps: apps).items
        try expect(Set(stale.map(\.client)) == [lost, "org.dachshouse.sibling", url("gone/tool").path], "Only permissions of missing apps and files are listed")
        try expect(stale.first { $0.client == lost }!.panes.map(\.label) == ["손쉬운 사용", "카메라"], "One entry per System Settings page")
        try expect(stale.first { $0.client == lost }!.caution == nil && stale.first { $0.client == "org.dachshouse.sibling" }!.caution?.hasPrefix("같은 제작사 앱 있음 · ") == true,
                   "Flag permissions whose vendor still has an app, and name it")
        var asked = [String]()
        let idle = l.clearStalePermissions([lost, appID, url("gone/tool").path]) { asked.append($0) }
        try expect(asked == [lost] && idle.cleared.isEmpty && idle.failed.count == 3, "Refuse apps that exist and bare paths; do not claim what is still recorded")
        let hiddenGrant = l.clearStalePermissions([lost]) { id in
            try sql("UPDATE access SET service = 'kTCCServiceUbiquity' WHERE client = '\(id)'")
        }
        try expect(hiddenGrant.cleared.isEmpty && hiddenGrant.failed.count == 1 && !hiddenGrant.state.items.contains { $0.client == lost },
                   "A record hidden by the UI filter is not a confirmed permission reset")
        try sql("UPDATE access SET service = 'kTCCServiceCamera' WHERE client = '\(lost)'")
        let swept = l.clearStalePermissions([lost]) { try sql("DELETE FROM access WHERE client = '\($0)'") }
        try expect(swept.cleared == [lost] && swept.failed.isEmpty && !swept.state.items.contains { $0.client == lost }, "Clear a missing app's permissions")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: store.path)
        if case .denied = l.stalePermissions(apps: apps) {} else { throw TestFailure(message: "Missing access is reported as such") }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.path)
        try Data("not a database, only text that is long enough".utf8).write(to: store)
        if case .failed = l.stalePermissions(apps: apps) {} else { throw TestFailure(message: "A broken record is reported as such") }
        let a = UUID().uuidString.lowercased()
        try write(".claude/projects/example/" + a + ".jsonl")
        try write(".claude/projects/example/" + a + "/subagents/agent-demo.jsonl")
        try write(".codex/sessions/2026/12/04/rollout-2026-12-04T01-02-03-" + a + ".jsonl")
        try write(".codex/sessions/2026/09/04/rollout-2026-09-04T01-02-03-" + a + ".jsonl.zst")
        try write(".codex/history.jsonl/keep.txt")
        try write(".claude/projects/example/" + UUID().uuidString + ".jsonl/keep.txt")
        for other in [".codex/auth.json",".codex/state_5.sqlite",".codex/worktrees/project/notes",".claude/settings.json",".claude/projects/example/unrelated.jsonl"] {
            try write(other)
        }
        try write(".claude/cache/entry")
        // Tool output kept beside a transcript, and the desktop app's cache under the name Electron gives it now.
        try write(".claude/projects/example/" + a + "/tool-results/output.txt")
        try write(".claude/projects/example/notes/tool-results/keep.txt")
        try write(".claude/projects/example/" + UUID().uuidString.lowercased() + "/tool-results")
        try write(".claude/projects/example/memory/MEMORY.md")
        try write("Library/Application Support/Claude/Cache.noindex/Cache_Data/entry")
        try write("Library/Application Support/Claude/Crashpad/completed/report.dmp")
        try write("Library/Application Support/Claude/Crashpad/settings.dat")
        try write("Library/Application Support/Claude/config.json")
        var ai = l.aiRules().compactMap { $0.item() }
        try expect(ai.filter { $0.kind == .history }.count == 5 && ai.filter { $0.kind == .cache }.count == 2 && ai.filter { $0.kind == .log }.count == 1 && ai.count == 8,
                   "Scoped AI rules exclude accounts, projects, memory, settings and state databases")
        let toolOutput = ai.first { $0.kind == .history && $0.stamp.directory }
        // The walk may spell the temporary folder with /private in front.
        try expect(toolOutput?.id.hasSuffix("/.claude/projects/example/" + a + "/tool-results") == true && toolOutput?.recentUse != nil,
                   "Only the tool output folder of a session is offered, and one written today is locked like its transcript")
        let fresh = ai.first { $0.kind == .history && $0.stamp.regular }!
        let refused = l.moveToTrash([fresh]) { _ in throw TestFailure(message: "Should not execute") }
        try expect(refused.failed.first?.contains("24시간") == true, "Keep a transcript used within a day even when no process holds it open")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86400)], ofItemAtPath: fresh.id)
        ai = l.aiRules().compactMap { $0.item() }
        let session = ai.first { $0.id == fresh.id }!
        let handle = try FileHandle(forReadingFrom: session.url)
        let active = l.moveToTrash([session]) { _ in throw TestFailure(message: "Should not execute") }
        try handle.close()
        try expect(active.failed.first?.contains("사용 중") == true, "Skip open transcript")
        let cache = ai.first { $0.kind == .cache }!
        try fm.moveItem(at: cache.url, to: url("moved-cache"))
        try fm.createSymbolicLink(at: cache.url, withDestinationURL: url("moved-cache"))
        let swapped = l.moveToTrash([cache]) { _ in throw TestFailure(message: "Should not execute") }
        try expect(swapped.moved.isEmpty && swapped.failed.first?.contains("검사 후 바뀌었거나") == true, "Reject a path replaced with a link")
        ai = l.aiRules().compactMap { $0.item() }
        try expect(!ai.contains { $0.id == cache.id }, "Do not offer links for removal")
        let orphan = "org.dachshouse.missing-" + a
        try write("Library/Caches/" + orphan + "/cache")
        let remains = l.leftovers(apps: apps)
        try expect(remains.contains { $0.title == orphan } && !remains.contains { $0.title == appID }, "Orphan candidate checks")
        // Exercise the real Foundation Trash operation with one uniquely named fixture and restore it.
        var destination: NSURL?
        let gone = l.moveToTrash([session]) { try fm.trashItem(at: $0, resultingItemURL: &destination) }
        try expect(gone.moved.count == 1 && destination != nil && !fm.fileExists(atPath: session.id), "Real Trash move")
        if let destination { try fm.moveItem(at: destination as URL, to: session.url) }
        // Loose copies outside the install folders
        try write("Work/proj/build/Sample.app/Contents/Info.plist", plist)
        try fm.createDirectory(at: url("Work/proj/build/Sample.app/Contents/MacOS"), withIntermediateDirectories: true)
        var mixed = l
        mixed.strayFinder = { [url("Work/proj/build/Sample.app"), url("Apps/Tools/Sample.app")] }
        let both = mixed.inventory()
        let copy = both.first { $0.placement == .build }, real = both.first { $0.placement == .installed }
        try expect(both.count == 2 && copy != nil && real != nil, "Installed app and build copy are told apart")
        try expect(mixed.appRules(copy!, apps: both).map(\.kind) == [.app], "A build copy never owns the installed app's data")
        try expect(mixed.appRules(real!, apps: both).contains { $0.kind == .prefs }, "A build copy does not hide the installed app's data")
        let bundles = mixed.bodies(of: both, apps: both)
        try expect(Set(bundles.map(\.id)) == Set(both.map(\.id)) && bundles.allSatisfy { $0.kind == .app }, "Several copies at once move their bundles and nothing else")
        // Copies macOS knows about that the inventory does not list, such as a mounted installer image
        try write("Mount/Sample.app/Contents/Info.plist", plist)
        try fm.createDirectory(at: url("Mount/Sample.app/Contents/MacOS"), withIntermediateDirectories: true)
        try write("Library/Shared/Sample.app/Contents/Info.plist", plist)
        var mounted = l
        mounted.registeredCopies = { _ in [url("Mount/Sample.app"), url("Apps/Tools/Sample.app")] }
        try expect(mounted.appRules(app, apps: apps).contains { $0.kind == .prefs }, "A loose unlisted copy does not hide the installed app's data")
        try expect(mounted.clearPermissions(of: app, apps: apps, using: recorder).contains("사본") && resets == [appID], "A loose unlisted copy keeps permissions")
        var hidden = l
        hidden.registeredCopies = { _ in [url("Library/Shared/Sample.app"), url("Gone/Sample.app")] }
        try expect(hidden.appRules(app, apps: apps).map(\.kind) == [.app] && hidden.outsideOwners(of: app, apps: apps) == [url("Library/Shared/Sample.app")], "An installed unlisted copy keeps the data")
        try expect(isStrayLocation(url("Work/proj/build/Sample.app").path, home: base) && !isStrayLocation(url("Work/node_modules/x/Sample.app").path, home: base), "Stray locations")
        // An app shipped inside a framework or an archive is a part of it, not a copy to clear away
        for inside in ["Carriers/build/Kit.framework/Versions/B/Updater.app", "Carriers/build/Sample.xcarchive/Products/Applications/Sample.app",
                       "Carriers/build/Upper.Framework/Updater.app"] {
            try fm.createDirectory(at: url(inside + "/Contents/MacOS"), withIntermediateDirectories: true)
            try expect(!isStrayLocation(url(inside).path, home: base), "An app inside another bundle is not listed as a copy: " + inside)
        }
        try fm.createDirectory(at: url("Carriers/build/Kit/Updater.app/Contents/MacOS"), withIntermediateDirectories: true)
        try expect(isStrayLocation(url("Carriers/build/Kit/Updater.app").path, home: base), "A build copy beside a framework is still listed")
        try fm.removeItem(at: url("Carriers"))
        try expect(Placement.of(url("Apps/Claude.app"), bundle: "com.google.Chrome.app.abc", stray: false, home: base) == .web, "Web shortcut")
        // Login items, leftovers
        func agent(_ name: String, _ program: String) throws {
            try write("Library/LaunchAgents/" + name + ".plist", PropertyListSerialization.data(fromPropertyList: ["Label": name, "ProgramArguments": [program]], format: .xml, options: 0))
        }
        try agent("own", app.url.path + "/Contents/MacOS/Sample")
        try agent("dead", "/Applications/Definitely Missing.app/run")
        try agent("alive", "/bin/ls")
        try expect(l.appRules(app, apps: apps).contains { $0.url.lastPathComponent == "own.plist" }, "Login item belongs to its app")
        try write("Library/Preferences/my-test-" + UUID().uuidString + ".plist")
        try write("Library/Application Support/org.dachshouse.gone/data")
        try write("Library/Application Support/net.elsewhere.gone/data")
        try write("Library/Caches/GoneVendor/blob", Data(repeating: 1, count: 100_000_001))
        try write("Library/Caches/TinyVendor/blob")
        let names = Set(l.leftovers(apps: apps).map { $0.url.lastPathComponent })
        try expect(names.contains("dead.plist") && !names.contains("alive.plist"), "Only agents with a missing program are leftovers")
        try write("Locked/tool")
        try agent("net.locked.tool", url("Locked/tool").path)
        try write("Library/Application Support/net.locked.tool/data")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: url("Locked").path)
        let unread = Set(l.leftovers(apps: apps).map { $0.url.lastPathComponent })
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url("Locked").path)
        try expect(!unread.contains("net.locked.tool.plist") && !unread.contains("net.locked.tool"),
                   "A program that cannot be checked is not missing, and its service keeps its data")
        var away = l
        away.appRoots.append(URL(fileURLWithPath: "/Volumes/DachsHouse-Missing-" + UUID().uuidString + "/Apps"))
        func note(_ layout: Layout) -> String? { layout.leftovers(apps: apps).first { $0.title == "net.elsewhere.gone" }?.caution }
        try expect(note(l) == nil && note(away)?.contains("디스크") == true, "Data may belong to apps on a disk that is not connected")
        try expect(names.contains { $0.hasPrefix("my-test-") } && !names.contains(appID + ".plist"), "Throwaway test settings")
        try expect(names.contains("net.elsewhere.gone") && !names.contains("org.dachshouse.gone"), "A remaining app of the same vendor protects data")
        try expect(names.contains("GoneVendor") && !names.contains("TinyVendor"), "Large vendor caches")
        // The paths a selection would carry: a listing may spell the folder above differently from the fixture.
        let goneVendor = l.leftovers(apps: apps).first { $0.url.lastPathComponent == "GoneVendor" }!.url.path
        let tinyVendor = URL(fileURLWithPath: goneVendor).deletingLastPathComponent().appendingPathComponent("TinyVendor").path
        let narrowed = l.leftovers(apps: apps, only: [goneVendor, tinyVendor])
        try expect(narrowed.contains { $0.url.path == goneVendor && $0.measured?.bytes ?? 0 >= 100_000_000 } && !narrowed.contains { $0.url.path == tinyVendor }
                   && narrowed.contains { $0.url.lastPathComponent == "net.elsewhere.gone" },
                   "A move measures the selected vendor caches only, still refuses a small one, and knows every other leftover")
        try expect(!l.leftovers(apps: apps, only: []).contains { $0.url.path == goneVendor }, "A vendor cache that was not selected is not measured for a move")
        try expect(l.leftovers(apps: apps).first { $0.url.path == goneVendor }?.item()?.size.bytes ?? 0 >= 100_000_000, "The row shows the size the rule already measured")
        try agent("net.running.syncd", "/bin/ls")
        try agent("net.orphaned.app.helper", "/bin/ls")
        for path in ["net.running.syncd/state.db", "net.running.syncd.extra/a", "net.running.other/a", "net.orphaned.app/a"] { try write("Library/Application Support/" + path) }
        let served = Set(l.leftovers(apps: apps).map { $0.url.lastPathComponent })
        try expect(!served.contains("net.running.syncd") && !served.contains("net.running.syncd.extra"), "A background service without an app keeps its data")
        try expect(served.contains("net.running.other") && served.contains("net.orphaned.app"), "A helper left behind does not hide the data of its removed app")
        // One vendor spread over many folders reads as one group
        try write("Library/HTTPStorages/com.gonevendor.helper/a")
        try write("Library/Application Support/com.gonevendor.desk/a")
        try agent("com.gonevendor.agent", "/Applications/Definitely Missing.app/run")
        try write("Library/Caches/org.dachshouse.sibling/a")
        let parts = CandidateGroup.make(l.leftovers(apps: apps).compactMap { $0.item() })
        try expect(Set(parts.first { $0.id == "GoneVendor" }!.items.map(\.owner)) == ["캐시", "웹 저장소", "앱 데이터", "자동 실행"], "Group leftovers by software")
        try expect(parts.first?.id == "GoneVendor" && parts.first?.caution == nil, "Largest software first")
        try expect(parts.first { g in g.items.contains { $0.title == "org.dachshouse.sibling" } }?.caution != nil, "Flag files whose vendor still has an app")
        try expect(parts.contains { $0.id == "My-test" }, "Group test settings by prefix")
        // More places that carry an app's ID
        func relative(_ path: String) -> String { String(path.dropFirst(base.path.count + 1)) }
        let host = "9225F535-38AC-5B12-96FA-368EC7C6F6AE"
        let recents = "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/"
        let ownPlaces = ["Library/Preferences/ByHost/\(appID).\(host).plist", "Library/Preferences/ByHost/\(appID).ShipIt.\(host).plist",
                         "Library/Cookies/\(appID).binarycookies", recents + appID.lowercased() + ".sfl3", "C/\(appID)",
                         "Library/Caches/com.apple.nsurlsessiond/Downloads/\(appID)", "Library/Caches/SentryCrash/Sample"]
        for path in ownPlaces { try write(path.hasSuffix(appID) || path.hasSuffix("Sample") ? path + "/file" : path) }
        for path in ["Library/Preferences/ByHost/\(appID)-other.\(host).plist", "Library/Preferences/ByHost/\(appID).notes.plist",
                     recents + appID.lowercased() + "-other.sfl3", "C/\(appID)-other/file"] { try write(path) }
        let owned = Set(l.appRules(app, apps: apps).compactMap { $0.item() }.map { relative($0.id) })
        try expect(owned.isSuperset(of: ownPlaces) && !owned.contains { $0.contains("-other") || $0.hasSuffix("notes.plist") },
                   "Per-host settings, cookies, recent documents and the system cache folder belong to the app with exactly that ID")
        try expect(Layout.hostDomain("a.b.c.\(host).plist") == "a.b.c" && Layout.hostDomain("a.b.c.plist") == nil && Layout.hostDomain(host + ".plist") == nil
                   && Layout.recentsOwner("a.b.c.sfl3") == "a.b.c" && Layout.recentsOwner("a.b.c.plist") == nil, "Names that carry an ID with something after it")
        try expect(groupParts("UBF8T346G9.Office") == ("UBF8T346G9", "Office") && groupParts("4FG648TM2A.group.com.aone.keka") == ("4FG648TM2A", "com.aone.keka")
                   && groupParts("group.com.example.app") == (nil, "com.example.app") && groupParts("com.example.app") == (nil, "com.example.app")
                   && groupParts("lowercase1.name").team == nil, "Team and group prefixes of a shared container")
        try expect(vendorKey("com.Adobe.acc.Helper") == "com.adobe" && vendorKey("io.github.someone.tool") == "io.github.someone"
                   && vendorKey("com.github.GitHubClient") == "com.github.githubclient" && vendorKey("solo") == "solo", "The maker's part of an ID")
        func job(_ name: String, _ arguments: [String]) throws {
            try write("Library/LaunchAgents/" + name + ".plist", PropertyListSerialization.data(fromPropertyList: ["Label": name, "ProgramArguments": arguments], format: .xml, options: 0))
        }
        try job(appID + ".helper", ["/bin/ls"])
        try job(appID + ".pro.sync", ["/bin/ls"])
        func agents(_ list: [MacApp]) -> Set<String> { Set(l.appRules(app, apps: list).filter { $0.title.contains("자동 실행") }.map(\.url.lastPathComponent)) }
        try expect(agents(apps) == ["own.plist", appID + ".helper.plist", appID + ".pro.sync.plist"]
                   && agents(apps + [otherApp(appID + ".pro", name: "Pro")]) == ["own.plist", appID + ".helper.plist"],
                   "A login item named after the app is its own unless another app is closer to that name")
        // Leftovers in the places macOS names after an app, and what must stay
        let team = "ABCDE12345"
        let goneFiles = ["Library/Containers/net.vanished.app", "Library/Containers/net.vanished.app.share", "Library/Application Scripts/net.vanished.app",
                         "Library/Group Containers/\(team).net.vanished.shared", "Library/Group Containers/\(team).Suite", "Library/Group Containers/group.net.vanished.app",
                         "Library/Application Scripts/\(team).Suite", "C/net.vanished.app"]
        let stays = ["Library/Group Containers/group.is.workflow.my.app", "Library/Group Containers/group.com.apple.notes", "Library/Group Containers/group.short.name",
                     "Library/Group Containers/KEEPTEAM99.Suite", "Library/Group Containers/group.net.declared.box", "Library/Group Containers/PlainName",
                     "Library/Group Containers/net.plain.reverse.name", "Library/Containers/Product.Service.0", "Library/Containers/net.plugin.audio",
                     "Library/Containers/com.apple.gone", "Library/Application Scripts/" + UUID().uuidString, "Temp/tomcat.8080.123", "Temp/net.vanished.app",
                     "Library/Containers/Product.Service", "Library/Group Containers/\(team).org.dachshouse.shared"]
        for path in goneFiles + stays { try write(path + "/file") }
        let goneSettings = ["Library/Cookies/net.vanished.app.binarycookies", "Library/Preferences/net.vanished.app.plist", "Library/Preferences/ByHost/net.vanished.app.\(host).plist",
                            recents + "net.vanished.app.sfl3"]
        let keptSettings = ["Library/Preferences/net.solo.settings.plist", "Library/Preferences/jetbrains.iu.253.plist", "Library/Preferences/ByHost/net.solo.settings.\(host).plist",
                            "Library/Preferences/group.com.apple.mail.plist", "Library/Preferences/net.vanished.app.plist.lockfile"]
        for path in goneSettings + keptSettings { try write(path) }
        try write("Library/Audio/Plug-Ins/Components/Tone.component/Contents/Info.plist",
                  PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "net.plugin.audio"], format: .xml, options: 0))
        var signed = app
        signed.team = "KEEPTEAM99"
        signed.groups = ["group.net.declared.box"]
        signed.nested = ["Product.Service.0"]
        let places = Set(l.leftovers(apps: [signed]).map { relative($0.url.path) })
        try expect(places.isSuperset(of: goneFiles + goneSettings), "Containers, shared containers, script folders, cookies and settings of a removed app are found: missing "
                   + Set(goneFiles + goneSettings).subtracting(places).sorted().joined(separator: ", "))
        try expect(places.isDisjoint(with: stays + keptSettings), "System groups, a team or group that an app still has, services and plug-ins named apart from their app, "
                   + "settings nothing else vouches for and the temporary folder stay: listed " + places.intersection(stays + keptSettings).sorted().joined(separator: ", "))
        try expect(Set(l.leftovers(apps: apps).map { relative($0.url.path) }).isSuperset(of: ["Library/Group Containers/KEEPTEAM99.Suite", "Library/Group Containers/group.net.declared.box"]),
                   "Without the app that signed for them, the same shared containers are leftovers")
        // An app macOS still knows about keeps its files, unless the only copy is in the Trash.
        var registered = l
        registered.registeredCopies = { $0 == "net.vanished.app" ? [url("Elsewhere/Sample.app")] : [] }
        var discarded = l
        try write(".Trash/Vanished.app/Contents/Info.plist")
        discarded.registeredCopies = { _ in [url(".Trash/Vanished.app"), URL(fileURLWithPath: "/Volumes/Disk/.Trashes/501/Vanished.app"), url("NoSuchFolder/Vanished.app")] }
        func container(_ layout: Layout) -> Bool { layout.leftovers(apps: apps).contains { relative($0.url.path) == "Library/Containers/net.vanished.app" } }
        try expect(!container(registered) && container(discarded), "A copy outside the app folders keeps its data; one in the Trash or already gone does not")
        // Every leftover says what it was judged by, and a caution names the app it may belong to.
        func why(_ layout: Layout, _ path: String) -> String? { layout.leftovers(apps: apps).first { relative($0.url.path) == path }?.reason }
        try expect(why(l, "Library/Containers/net.vanished.app") == "이 ID를 쓰는 앱·서비스 없음" && why(discarded, "Library/Containers/net.vanished.app") == "앱이 휴지통에 있음",
                   "A leftover says that nothing uses its ID, or that its app is in the Trash")
        try expect(why(l, "Library/Preferences/net.vanished.app.plist") == "같은 ID의 샌드박스 데이터도 남음" && why(l, "Library/Group Containers/\(team).Suite") == "서명 팀 \(team)의 앱 없음"
                   && why(l, "Library/Group Containers/group.net.vanished.app") == "이 그룹을 쓰는 앱 없음" && why(l, "Library/LaunchAgents/dead.plist") == "실행할 파일 없음 · /Applications/Definitely Missing.app/run",
                   "Settings name what vouched for them, a shared container its team or group, and an agent the file it cannot start")
        try expect(l.leftovers(apps: apps).allSatisfy { $0.reason?.isEmpty == false }, "No leftover is listed without saying why")
        let flagged = l.leftovers(apps: apps).first { $0.title == "org.dachshouse.sibling" }?.caution ?? ""
        try expect(flagged.hasPrefix("같은 제작사 앱 있음 · ") && apps.contains { flagged.hasSuffix($0.name) }, "A caution names the installed app of the same maker: " + flagged)
        // Login items that start an interpreter
        try job("net.scripted.job", ["/bin/sh", url("gone/job.sh").path])
        try job("net.inline.job", ["/bin/sh", "-c", "/no/such/tool --flag"])
        try job("net.present.job", ["/bin/sh", url("scripts/early.sh").path])
        try write("scripts/early.sh")
        try write("Library/LaunchAgents/net.opaque.job.plist", PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": ["tool-on-the-path"]], format: .xml, options: 0))
        for name in ["net.scripted.job", "net.inline.job", "net.opaque.job"] { try write("Library/Application Support/" + name + "/data") }
        let jobs = Set(l.leftovers(apps: apps).map { relative($0.url.path) })
        try expect(jobs.contains("Library/LaunchAgents/net.scripted.job.plist") && jobs.contains("Library/Application Support/net.scripted.job"),
                   "An agent whose script is gone is a leftover, and so is its data")
        try expect(jobs.isDisjoint(with: ["net.inline.job", "net.present.job", "net.opaque.job"].flatMap { ["Library/LaunchAgents/" + $0 + ".plist", "Library/Application Support/" + $0] }),
                   "A command line, a script in place and an agent that cannot be read all count as running, and keep their data")
        // A folder some process is using
        try write("Library/Application Support/net.heldopen.app/state.db")
        let heldItem = l.leftovers(apps: apps).first { $0.title == "net.heldopen.app" }!.item()!
        try expect(heldItem.doubt != nil && heldItem.recentUse == nil, "A leftover written today is doubtful, not locked")
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        reader.arguments = ["-f", heldItem.url.appendingPathComponent("state.db").path]
        reader.standardOutput = FileHandle.nullDevice
        try reader.run()
        usleep(300_000)
        let heldMove = l.moveToTrash([heldItem]) { _ in throw TestFailure(message: "Should not execute") }
        reader.terminate()
        reader.waitUntilExit()
        try expect(heldMove.moved.isEmpty && heldMove.failed.first?.contains("사용 중인 프로세스 · tail") == true, "A folder with a file a process holds open stays")
        var freed = [String]()
        _ = l.moveToTrash([heldItem]) { freed.append($0.path) }
        try expect(freed == [heldItem.id], "The same folder moves once nothing holds it")
        // Whatever draws an app's icon keeps a file of the bundle open, so the app itself is judged by what runs, as before.
        let viewer = Process()
        viewer.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        viewer.arguments = ["-f", app.url.appendingPathComponent("Contents/Info.plist").path]
        viewer.standardOutput = FileHandle.nullDevice
        try viewer.run()
        usleep(300_000)
        let viewed = l.moveToTrash(body) { _ in }
        viewer.terminate()
        viewer.waitUntilExit()
        try expect(viewed.moved == [app.url.path], "A file of the bundle that another process reads does not keep an app from being removed")
        try expect(Layout.heldReason(heldItem.id, in: nil) != nil && Layout.heldReason(heldItem.id, in: [:]) == nil
                   && Layout.openInside([url("NoSuchFolder").path]) == [:], "When open files cannot be listed, every folder counts as in use")
        // Tool caches are listed with the build caches, not as something an app left behind.
        for path in ["Library/Caches/org.carthage.CarthageKit/a", "Library/pnpm/store/v3/a", "Library/Caches/pypoetry/cache/a", "Library/Caches/pypoetry/virtualenvs/env/a",
                     "Library/Developer/Xcode/iOS DeviceSupport/18.0/a"] { try write(path) }
        let toolPaths = Set(l.devRules().compactMap { $0.item() }.map { relative($0.id) })
        try expect(toolPaths.isSuperset(of: ["Library/Caches/org.carthage.CarthageKit", "Library/pnpm/store", "Library/Caches/pypoetry/cache", "Library/Developer/Xcode/iOS DeviceSupport"])
                   && !toolPaths.contains { $0.contains("virtualenvs") || $0 == "Library/Caches/pypoetry" }, "Downloads of more tools; the environments beside them stay")
        try expect(!l.leftovers(apps: apps).contains { relative($0.url.path) == "Library/Caches/org.carthage.CarthageKit" }, "A tool's cache is not an app's leftover")
        let ide = "Library/Caches/JetBrains/Sample2024.1/"
        for path in ["index/a", "full-line/models/a", "LocalHistory/changes.storageData", "caches/content.dat", "plugins/pending.zip", "jcef_cache/a"] { try write(ide + path) }
        try write(ide + "index/blob", Data(repeating: 1, count: 100_000_001))
        let ideRows = l.devRules().compactMap { $0.item() }.filter { relative($0.id).hasPrefix("Library/Caches/JetBrains") }
        try expect(Set(ideRows.map { relative($0.id) }) == [ide + "index", ide + "full-line"],
                   "Only what an IDE makes again: Local History, the text it points to and pending plug-ins stay")
        var ideMoved = [String]()
        _ = l.moveToTrash(ideRows) { ideMoved.append(relative($0.path)) }
        try expect(Set(ideMoved) == [ide + "index", ide + "full-line"], "Both pass the check right before a move")
        for path in ["Library/Caches/JetBrains", "Library/Caches/JetBrains/Sample2024.1", ide + "LocalHistory", ide + "caches"] {
            var forged = ideRows[0]
            forged = Candidate(url: url(path), title: forged.title, owner: forged.owner, kind: .cache, stamp: Stamp(url(path).path)!, size: forged.size, origin: .dev, group: forged.group)
            try expect(l.moveToTrash([forged]) { _ in throw TestFailure(message: "Should not execute") }.failed.count == 1, "Never moved as a build cache: " + path)
        }
        try expect(!l.leftovers(apps: []).contains { relative($0.url.path).hasPrefix("Library/Caches/JetBrains") }, "Nor listed whole as what a removed IDE left")
        // Folders an app names in its own manifest
        try write("Apps/Tools/Sample.app/Contents/Resources/app-update.yml", Data("provider: generic\nurl: ''\nupdaterCacheDirName: 'sample-updater'\n".utf8))
        try write("Apps/Tools/Sample.app/Contents/Resources/product-info.json",
                  Data(#"{"productVendor":"JetBrains","dataDirectoryName":"Sample2025.3","launch":[{"dataDirectoryName":"Other"}]}"#.utf8))
        let manifest = l.inventory().first { $0.bundle == appID }!
        try expect(manifest.updates == "sample-updater" && manifest.workspace == "JetBrains/Sample2025.3" && app.updates == nil && app.workspace == nil, "Folders named in the app's manifests")
        try expect(updateFolder(of: url("NoSuch.app")) == nil && workspaceFolder(of: url("NoSuch.app")) == nil, "No manifest, no folder")
        try write("Bad.app/Contents/Resources/app-update.yml", Data("updaterCacheDirName: ../../Documents".utf8))
        try write("Bad.app/Contents/Resources/product-info.json", Data(#"{"productVendor":"..","dataDirectoryName":"Documents"}"#.utf8))
        try expect(updateFolder(of: url("Bad.app")) == nil && workspaceFolder(of: url("Bad.app")) == nil, "A manifest cannot point outside its folder")
        try write("Odd.app/Contents/Resources/app-update.yml", Data("updaterCacheDirName: org.other.App".utf8))
        try expect(updateFolder(of: url("Odd.app")) == nil, "Nor name a folder that is not an updater's, such as another app's cache")
        let updates = "Library/Application Support/Caches/"
        for name in ["sample-updater", "ghost-updater", "another-updater"] { try write(updates + name + "/pending/update-info.json") }
        try write(updates + "bare-updater/installer.zip")
        try write(updates + "ghost-notes/pending/update-info.json")
        let ideFolders = ["Application Support", "Caches", "Logs"].map { "Library/" + $0 + "/JetBrains/Sample2025.3" }
        for path in ideFolders + ["Library/Application Support/JetBrains/Sample2025.2", "Library/Application Support/JetBrains/consentOptions"] { try write(path + "/file") }
        func claimed(_ app: MacApp, _ apps: [MacApp]) -> Set<String> { Set(l.appRules(app, apps: apps).compactMap { $0.item() }.map { relative($0.id) }) }
        let named = claimed(manifest, [manifest])
        try expect(named.isSuperset(of: ideFolders + [updates + "sample-updater"]), "The folders in the manifests go with the app")
        try expect(!named.contains { $0.hasSuffix("Sample2025.2") || $0.hasSuffix("consentOptions") || $0.hasSuffix("/JetBrains") || $0.contains("ghost") || $0.hasSuffix("/Caches") },
                   "Another version, what the maker's apps share and other apps' updates stay")
        var sibling = otherApp("org.dachshouse.twin", name: "Twin")
        sibling.updates = "Sample-Updater"; sibling.workspace = "jetbrains/sample2025.3"
        try expect(claimed(manifest, [manifest, sibling]).isDisjoint(with: ideFolders + [updates + "sample-updater"]), "A folder two apps name belongs to neither")
        let orphanUpdates = Set(l.leftovers(apps: [manifest, otherApp("com.example.electron", name: "Another")]).map { relative($0.url.path) }.filter { $0.hasPrefix(updates) })
        try expect(orphanUpdates == [updates + "ghost-updater"], "An update is a leftover only when no app names its folder, none has that name and the updater's own file is there: \(orphanUpdates.sorted())")
        try expect(l.leftovers(apps: []).contains { relative($0.url.path) == updates + "sample-updater" }, "Without its app the same folder is a leftover")
        // What an extension keeps outside its container
        let part = appID + ".Feature"
        let partPlaces = ["Library/HTTPStorages/\(part)", "Library/HTTPStorages/\(part).binarycookies", "Library/WebKit/\(part)", "Library/Preferences/ByHost/\(part).\(host).plist", "C/\(part)"]
        for path in partPlaces + ["Library/WebKit/\(part)-other", "Library/Preferences/ByHost/\(part)-other.\(host).plist"] { try write(path.hasSuffix("plist") || path.hasSuffix("cookies") ? path : path + "/file") }
        try expect(claimed(withHelper, [withHelper]).isSuperset(of: partPlaces) && !claimed(withHelper, [withHelper]).contains { $0.contains("-other") }, "Web data and per-host settings of an extension go with its app")
        try expect(claimed(withHelper, [withHelper, helper]).isDisjoint(with: partPlaces) && claimed(app, [app]).isDisjoint(with: partPlaces), "Not when the extension is an app of its own, or not this app's")
        // The updater keeps downloads under Caches now. A large one there is not a cache that nobody owns.
        let newer = "Library/Caches/"
        for name in ["sample-updater", "ghost-updater"] {
            try write(newer + name + "/pending/update-info.json")
            try write(newer + name + "/pending/Update.zip", Data(repeating: 1, count: 100_000_001))
        }
        try write(newer + "bare-updater/blob", Data(repeating: 1, count: 100_000_001))
        try write(newer + "net.dotted.name-updater/pending/update-info.json")
        try write(newer + "com.example.electron-updater/file")
        try expect(claimed(manifest, [manifest]).isSuperset(of: [newer + "sample-updater", updates + "sample-updater"]), "Both places the updater has used go with the app")
        try expect(claimed(manifest, [manifest, sibling]).isDisjoint(with: [newer + "sample-updater"]), "In either place a folder two apps name belongs to neither")
        let laterUpdates = l.leftovers(apps: [manifest, otherApp("com.example.electron", name: "Another")]).filter { relative($0.url.path).hasPrefix(newer) && $0.url.lastPathComponent.hasSuffix("-updater") }
        try expect(laterUpdates.map { relative($0.url.path) }.sorted() == [newer + "ghost-updater", newer + "net.dotted.name-updater"] && laterUpdates.allSatisfy { $0.owner == "업데이트 파일" },
                   "Under Caches an update is listed once, as an update, and never for an installed app or without the updater's own file: \(laterUpdates.map { relative($0.url.path) }.sorted())")
        let lateUpdate = laterUpdates.first { $0.url.lastPathComponent == "ghost-updater" }!.item()!
        var updateMoved = [String]()
        _ = l.moveToTrash([lateUpdate]) { updateMoved.append(relative($0.path)) }
        try expect(updateMoved == [newer + "ghost-updater"], "And passes the check right before a move")
        try write("Library/Caches/main.kts.compiled.cache/a")
        try expect(l.devRules().contains { relative($0.url.path) == "Library/Caches/main.kts.compiled.cache" }
                   && !l.leftovers(apps: []).contains { $0.url.lastPathComponent == "main.kts.compiled.cache" }, "A script cache with dots in its name is a tool's, not an app's")
        // Helpers an app keeps outside PlugIns, as Electron does in Frameworks, and the caches WebKit keeps for each app
        let desk = "net.shellmaker.Desk", deskPart = desk + ".helper.GPU"
        func identity(_ id: String) throws -> Data { try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"], format: .xml, options: 0) }
        try write("Electron/Desk.app/Contents/Info.plist", identity(desk))
        try write("Electron/Desk.app/Contents/Frameworks/Desk Helper (GPU).app/Contents/Info.plist", identity(deskPart))
        try write("Electron/Desk.app/Contents/Frameworks/Shared.framework/Versions/Current/Resources/Info.plist", identity("org.sharedkit.Framework"))
        let deskApp = Layout(home: base, roots: [url("Electron")], temp: url("Temp")).inventory()[0]
        try expect(deskApp.embedded == [deskPart] && deskApp.nested.contains("org.sharedkit.Framework"), "A helper in Frameworks that carries the app's ID is the app's; a framework named apart is only protected")
        let deskOwn = ["C/\(deskPart)", "Library/Preferences/\(deskPart).plist", "C/com.apple.WebKit.GPU+\(desk)", "C/com.apple.WebKit.Networking+\(desk)", "C/com.apple.WebKit.WebContent+\(deskPart)"]
        let deskStays = ["C/com.apple.WebKit.GPU+\(desk)-other", "C/org.sharedkit.Framework", "C/unknown.service+\(desk)", "Library/Preferences/org.sharedkit.Framework.plist", "C/com.apple.WebKit.GPU+com.apple.gone"]
        for path in deskOwn + deskStays { try write(path.hasSuffix("plist") ? path : path + "/file") }
        try expect(claimed(deskApp, [deskApp]).isSuperset(of: deskOwn) && claimed(deskApp, [deskApp]).isDisjoint(with: deskStays),
                   "Files of a helper anywhere in the bundle and the web caches named after the app go with it; another ID, a shared framework and a name WebKit did not write stay")
        let deskCopy = MacApp(url: url("Work/proj/build/Desk.app"), name: "Desk", bundle: desk, version: "1", modified: nil, protected: false, source: app.source,
                              placement: .build, embedded: deskApp.embedded, nested: deskApp.nested)
        var keeper = otherApp("net.other.holder", name: "Holder")
        keeper.nested = [deskPart]
        try expect(claimed(deskApp, [deskApp, deskCopy]).isSuperset(of: deskOwn), "A build copy holds the same helpers and does not keep the installed app from its own")
        try expect(claimed(deskApp, [deskApp, keeper]).isDisjoint(with: ["C/\(deskPart)", "Library/Preferences/\(deskPart).plist", "C/com.apple.WebKit.WebContent+\(deskPart)"])
                   && claimed(deskApp, [deskApp, keeper]).contains("C/com.apple.WebKit.GPU+\(desk)"), "A helper another app also holds stays, and the app's own web cache still goes")
        let webLeft = l.leftovers(apps: apps).filter { $0.url.path.contains("+") }
        // "-other" is the ID of another app, and that one is not installed either.
        try expect(Set(webLeft.map { relative($0.url.path) }) == ["C/com.apple.WebKit.GPU+\(desk)", "C/com.apple.WebKit.Networking+\(desk)", "C/com.apple.WebKit.WebContent+\(deskPart)", "C/com.apple.WebKit.GPU+\(desk)-other"]
                   && webLeft.allSatisfy { $0.title == $0.url.lastPathComponent }, "Web caches of a removed app are leftovers under their full names; Apple's and unknown ones are not")
        try expect(l.leftovers(apps: [deskApp]).filter { $0.url.path.contains("+") }.map { relative($0.url.path) } == ["C/com.apple.WebKit.GPU+\(desk)-other"], "With the app installed its own are not")
        var webMoved = [String]()
        _ = l.moveToTrash([webLeft[0].item()!]) { webMoved.append($0.path) }
        try expect(webMoved == [webLeft[0].url.path], "A web cache passes the check right before a move")
        // A manifest is the app's own word. It cannot name a folder another app is known by.
        for path in ["Library/Application Support/Code/User", "Library/Application Support/Another/Data", "Library/Caches/net.maker.tool-updater"] { try write(path + "/file") }
        var greedy = manifest
        greedy.workspace = "Code/User"; greedy.updates = "net.maker.tool-updater"
        try expect(!claimed(greedy, [greedy]).contains("Library/Application Support/Code/User") && claimed(greedy, [greedy]).contains("Library/Caches/net.maker.tool-updater"),
                   "A folder inside a known app's profile is refused; an updater's folder nobody else is known by is taken")
        try expect(!claimed(greedy, [greedy, otherApp("net.maker.tool-updater", name: "Tool")]).contains("Library/Caches/net.maker.tool-updater"), "Not when it is another app's ID")
        greedy.workspace = "Another/Data"
        try expect(claimed(greedy, [greedy]).contains("Library/Application Support/Another/Data")
                   && !claimed(greedy, [greedy, otherApp("net.other.maker", name: "Another")]).contains("Library/Application Support/Another/Data"), "Nor a folder under another app's name")
        // A helper can run while its app is closed. Its files wait for it, not only for the app.
        var hosting = otherApp("com.apple", name: "Host")
        hosting.embedded = ["com.apple.finder"]
        try write("Library/Preferences/com.apple.finder.plist")
        let partRule = l.appRules(hosting, apps: [hosting]).first { $0.url.lastPathComponent == "com.apple.finder.plist" }!
        try expect(partRule.partID == "com.apple.finder" && l.appRules(app, apps: apps).allSatisfy { $0.partID == nil }, "Files of a part carry its ID; the app's own do not")
        if Layout.runningBundleIDs.contains("com.apple.finder") {
            try expect(partRule.inUse(partRule.currentStamp()!)?.contains("com.apple.finder") == true, "A part that is running keeps its files though its app is not")
        }
        // A shared crash folder is the same folder however the disk spells it.
        let lowerHome = Layout(home: url("LowerHome"), roots: [url("LowerHome/Apps")], temp: url("LowerHome/T"))
        try write("LowerHome/Library/Application Support/com.bugsnag.bugsnag/net.vanished.app/report")
        // The rule spells the folder its own way, so the answer is compared without case.
        let lowerLeft = Set(lowerHome.leftovers(apps: []).map { String($0.url.path.dropFirst(url("LowerHome").path.count + 1)).lowercased() })
        try expect(lowerLeft == ["library/application support/com.bugsnag.bugsnag/net.vanished.app"], "The folder many apps report into is never offered whole: \(lowerLeft.sorted())")
        // Crash reports sit in one folder that many apps share
        for (folder, _) in Layout.crashFolders {
            for id in [appID, "net.vanished.app"] { try write("Library/" + folder + "/" + id + "/report") }
            let left = Set(l.leftovers(apps: apps).map { relative($0.url.path) })
            try expect(left.contains("Library/" + folder + "/net.vanished.app") && !left.contains("Library/" + folder) && !left.contains("Library/" + folder + "/" + appID),
                       "Only the reports of the removed app are leftovers, never the shared folder: " + folder)
            try expect(claimed(app, apps).contains("Library/" + folder + "/" + appID) && !claimed(app, apps).contains("Library/" + folder), "An app's reports go with it: " + folder)
        }
        // Jobs that launchd still runs after their file is moved
        var stopped = [String](), order = [String]()
        var launching = l
        launching.endAgent = { label, file in stopped.append(label + " " + file.lastPathComponent); order.append("end"); return label == "dead" ? true : false }
        let deadItem = l.leftovers(apps: apps).first { $0.url.lastPathComponent == "dead.plist" }!.item()!
        let ended = launching.moveToTrash([deadItem]) { _ in order.append("move") }
        try expect(order == ["move", "end"] && stopped == ["dead dead.plist"] && ended.notes == ["자동 실행 해제 · dead"], "A login item is ended once its file has moved")
        _ = launching.moveToTrash([deadItem]) { _ in throw HouseError("거절") }
        var changedAgent = deadItem
        changedAgent.stamp.inode += 1
        _ = launching.moveToTrash([changedAgent, heldItem]) { _ in }
        try expect(stopped.count == 1, "A login item that stays where it is keeps running, and other files end nothing")
        let ownAgent = l.appRules(app, apps: apps).first { $0.url.lastPathComponent == "own.plist" }!.item()!
        try expect(launching.moveToTrash([ownAgent]) { _ in }.notes.first?.contains("끄지 못했습니다") == true, "A login item that would not end is reported")
        try expect(l.moveToTrash([deadItem]) { _ in }.notes.isEmpty && l.agentLabel(url("Library/Preferences/dead.plist")) == nil, "Nothing is said when nothing was running")
        let jobFile = URL(fileURLWithPath: "/Users/x/Library/LaunchAgents/a.b.plist"), printed = "gui/501/a.b = {\n\tactive count = 1\n\tpath = \(jobFile.path)\n\tprogram = /x\n}"
        /// Answers `print` from `prints`, one per call, and `bootout` with `out`.
        func ending(_ label: String, _ prints: [(Int32, String)], out: Int32) -> (Bool?, [String]) {
            var prints = prints, calls = [String]()
            let result = LaunchJobs.end(label, jobFile) { arguments in
                calls.append(arguments.joined(separator: " "))
                if arguments[0] == "bootout" { return CommandResult(code: out, data: Data()) }
                guard !prints.isEmpty else { return nil }
                let next = prints.removeFirst()
                return CommandResult(code: next.0, data: Data(next.1.utf8))
            }
            return (result, calls)
        }
        let service = "gui/\(getuid())/a.b"
        try expect(ending("a.b", [(0, printed)], out: 0) == (true, ["print " + service, "bootout " + service]), "A loaded job is ended by its label")
        try expect(ending("a.b", [(113, ""), (113, "")], out: 0).0 == nil && ending("a.b", [], out: 0).0 == nil, "A job that is not loaded needs nothing")
        let foreign = ending("a.b", [(0, printed.replacingOccurrences(of: "/Users/x", with: "")), (113, "")], out: 0)
        try expect(foreign.0 == nil && !foreign.1.contains { $0.hasPrefix("bootout") }, "A job of the same name loaded from another file keeps running")
        try expect(ending("a.b", [(0, printed), (113, "")], out: 3).0 == true && ending("a.b", [(0, printed), (0, printed)], out: 5).0 == false
                   && ending("a.b", [(0, printed)], out: 5).0 == false, "Ended only when launchd says so")
        for label in ["", "com.apple.Finder", "a/b"] { try expect(ending(label, [(0, printed)], out: 0).1.isEmpty, "A label that is never asked about: " + label) }
        // Trash listing, on fixture folders only
        try write("FakeTrash/small")
        try write("FakeTrash/Big.app/blob", Data(repeating: 1, count: 500_000))
        try write("FakeTrash/.DS_Store")
        let bin = TrashBin.scan([url("FakeTrash"), url("NoSuchVolume")])
        try expect(bin.items.map(\.url.lastPathComponent) == ["Big.app", "small"] && bin.summary?.hasPrefix("2개") == true, "Trash lists largest first and ignores unreadable extra volumes")
        let measured = bin.items.map { TrashItem(url: $0.url, usage: Usage(url("NoSuchFile")), added: $0.added, stamp: $0.stamp) }
        try expect(TrashBin.scan([url("FakeTrash")], known: measured).bytes == bin.bytes, "A size that could not be read is not kept")
        let known = bin.items.map { TrashItem(url: $0.url, usage: Usage(url("FakeTrash/small")), added: $0.added, stamp: $0.stamp) }
        try write("FakeTrash/Later.app/blob", Data(repeating: 1, count: 300_000))
        try write("FakeTrash/small", Data(repeating: 1, count: 100_000))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url("FakeTrash/small").path)
        let again = TrashBin.scan([url("FakeTrash")], known: known)
        try expect(again.items.map(\.url.lastPathComponent) == ["Later.app", "small", "Big.app"], "Listing again measures only new and changed items")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: url("FakeTrash").path)
        let locked = TrashBin.scan([url("FakeTrash")])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url("FakeTrash").path)
        if case .denied = locked {} else { throw TestFailure(message: "Missing permission is reported as such, not as an empty trash") }
        try expect(locked.summary == nil, "No size is claimed for an unreadable trash")
        try expect(TrashBin.failure(code: 0, output: "") == nil && TrashBin.failure(code: 1, output: "error (-1743)")?.contains("자동화") == true, "Finder consent message")
        try expect(Layout.missingPaths("") == [] && Layout.missingPaths("lsof: status error on /a b: No such file or directory\n") == ["/a b"]
                   && Layout.missingPaths("lsof: can't read kernel name list\n") == nil, "Treat any lsof complaint but a missing file as open files")
        try write("Open/held.txt")
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        holder.arguments = ["-f", url("Open/held.txt").path]
        holder.standardOutput = FileHandle.nullDevice
        try holder.run()
        defer { holder.terminate() }
        usleep(300_000)
        try write("Open/idle.txt")
        let open = Layout.openFiles([url("Open/held.txt").path, url("Open/idle.txt").path, url("Open/gone.txt").path])
        try expect(open.contains { $0.hasSuffix("/Open/held.txt") } && open.contains { $0.hasSuffix("/Open/gone.txt") }
                   && !open.contains { $0.hasSuffix("/Open/idle.txt") }, "One missing file does not mark the whole batch as open")
        // Build outputs
        var dev = l
        dev.projectRoots = [url("Work")]
        for f in ["web/package.json", "web/node_modules/a/index.js", "web/dist/out.js", "orphan/node_modules/a.js", "rust/Cargo.toml", "rust/target/debug/.fingerprint/a", "rust/target/debug/deps/a",
                  "rust/target/keep/notes", "ios/.build/run/ModuleCache.noindex/a", "ios/.build/run/Build/a", "ios/.build/testflight/App.xcarchive/a", "java/build/a",
                  "kept/package.json", "kept/node_modules/a.js", "kept/.next/untracked",
                  "broken/package.json", "broken/.git", "broken/node_modules/keep.js",
                  "repo/package.json", "repo/node_modules/.git", "repo/node_modules/keep.js",
                  "py/.venv/pyvenv.cfg", "py/.venv/bin/python", "py/.venv/lib/site.py",
                  "thesis/pyvenv.cfg", "thesis/bin/python", "thesis/analysis.py", "thesis/data/results.csv"] { try write("Work/" + f) }
        let derived = "Library/Developer/Xcode/DerivedData/"
        for path in ["App/Build/out", "Release/App.xcarchive/Info.plist", "Release2/App.IPA", "File.xcarchive/Info.plist"] {
            try write(derived + path)
        }
        for args in [["init", "-q"], ["add", "-f", "node_modules"]] {
            _ = try runCommand(URL(fileURLWithPath: "/usr/bin/git"), ["-C", url("Work/kept").path] + args)
        }
        let devRules = dev.devRules()
        let outputs = devRules.filter { $0.url.path.hasPrefix(url("Work").path) }
        try expect(Set(outputs.map(\.title)) == ["web/node_modules", "rust/target/debug", "ios/.build/run", "kept/.next", "py/.venv"],
                   "Keep tracked folders, repositories, failed Git checks and projects that share a virtual environment's folder")
        let untracked = url("Work/web/node_modules").path, committed = url("Work/kept/node_modules").path, npm = url(".npm/_cacache").path
        let selectedOnly = Set(dev.devRules(only: [untracked, committed]).map(\.url.path))
        try expect(selectedOnly.contains(untracked) && !selectedOnly.contains(committed) && !selectedOnly.contains(url("Work/rust/target/debug").path),
                   "A move asks about the selected build folders only, and a committed one is still refused")
        let toolsOnly = Set(dev.devRules(only: [npm]).map(\.url.path))
        try expect(toolsOnly.contains(npm) && !toolsOnly.contains(untracked) && Set(devRules.map(\.url.path)).isSuperset(of: toolsOnly),
                   "A tool cache alone needs no walk through the projects")
        var twice = dev
        twice.projectRoots += [url("Work/web")]
        try expect(twice.devRules().filter { $0.url.path == untracked }.count == 1, "Project folders that overlap list a build folder once")
        var venvRoot = l
        venvRoot.projectRoots = [url("Work/thesis")]
        try expect(venvRoot.devRules().allSatisfy { !$0.url.path.hasPrefix(url("Work/thesis").path) }, "Never offer a project root as a virtual environment")
        for path in ["Library/Application Support/Host/Extension/package.json", "Library/Application Support/Host/Extension/node_modules/a.js"] { try write(path) }
        for folder in [".claude/local", ".codex/tool", "Work/web/.claude/worktrees/w"] {
            try write(folder + "/package.json")
            try write(folder + "/node_modules/a.js")
        }
        var homeRoot = l
        homeRoot.projectRoots = [base]
        let everywhere = homeRoot.devRules().map(\.url.path)
        try expect(!everywhere.contains { $0.hasPrefix(url(".claude").path + "/") || $0.hasPrefix(url(".codex").path + "/") }
                   && everywhere.contains(url("Work/web/.claude/worktrees/w/node_modules").path),
                   "With home as a project folder, the agents' own installations stay and worktrees inside a project are still found")
        try expect(everywhere.contains(url("Work/web/node_modules").path) && !everywhere.contains { $0.hasPrefix(url("Library/Application Support").path) },
                   "With home as a project folder, extensions other apps installed in Library stay out")
        for path in ["token", "accelerate/default_config.yaml", "lerobot/me/recorded/a", "hub/models--a/blob", "datasets/a/b", "xet/shard"] { try write(".cache/huggingface/" + path) }
        let hugging = l.devRules().compactMap { $0.item() }.map(\.url.path).filter { $0.contains("huggingface") }
        try expect(Set(hugging) == Set(["hub", "datasets", "xet"].map { url(".cache/huggingface/" + $0).path }), "Downloads can go; the Hugging Face login, settings and recordings stay")
        try expect(devRules.filter { $0.url.path.hasPrefix(url(derived).path) }.map(\.title) == ["App"],
                   "Keep archives and exported apps in DerivedData")
        let built = outputs.first { $0.title == "ios/.build/run" }!.item()!
        let busy = dev.moveToTrash([built]) { _ in throw TestFailure(message: "Should not execute") }
        try expect(busy.moved.isEmpty && busy.failed.first?.contains("24시간") == true, "A build folder changed today stays")
        var incomplete = built
        incomplete.stamp.seconds = 0
        incomplete.size = try JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":100,"partial":true}"#.utf8))
        try expect(incomplete.recentUse != nil, "An incomplete measurement cannot rule out recent changes")
        try expect((try? JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":5,"partial":false}"#.utf8)))?.bytes == 5, "Measurements saved by 0.1.0 still load")
        var watch = Watched(path: base.path)
        try write("Watch/one")
        watch.record(try FolderSnapshot.scan(url("Watch")))
        try write("Watch/two", Data(repeating: 0x71, count: 32768))
        watch.record(try FolderSnapshot.scan(url("Watch")))
        try expect(watch.last!.bytes > watch.before!.bytes && watch.last!.rows.count == 2, "Folder growth and previous measurement")
        let loaded = try JSONDecoder().decode(Watched.self, from: JSONEncoder().encode(watch))
        try expect(loaded.before?.bytes == watch.before?.bytes && loaded.last?.bytes == watch.last?.bytes, "Snapshot round trip")
        try write("Linked/one", Data(repeating: 1, count: 1 << 20))
        let single = Usage(url("Linked")).bytes
        for name in ["two", "three"] { try fm.linkItem(at: url("Linked/one"), to: url("Linked/" + name)) }
        try expect(single >= 1 << 20 && abs(Usage(url("Linked")).bytes - single) < 3, "Several names of one file take up its space once")
        try expect(VolumePoint.read() != nil, "System disk capacity")
        let prefix = url("test-brew")
        var managed = l
        managed.brewPrefixes = [prefix]
        let staged = "test-brew/Caskroom/sample/1.0"
        try fm.createDirectory(at: url(staged), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: url(staged + "/Sample.app"), withDestinationURL: app.url)
        try write("test-brew/Caskroom/sample/.metadata/INSTALL_RECEIPT.json",
                  Data(#"{"uninstall_artifacts":[{"app":["Sample.app"]},{"uninstall":[{"pkgutil":"org.example.package"}]}]}"#.utf8))
        let brew = prefix.appendingPathComponent("bin/brew")
        try write("test-brew/bin/brew", Data("#!/bin/sh\n[ \"$#\" = 3 ] && [ \"$1\" = uninstall ] && [ \"$2\" = --cask ] && [ \"$3\" = sample ] && [ \"$HOMEBREW_NO_AUTOREMOVE\" = 1 ]\n".utf8))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: brew.path)
        let managedApp = managed.inventory()[0]
        let source = managedApp.source
        try expect(source.channel == .brew && source.cask?.token == "sample", "Cask installed symlink attribution")
        try expect(!managed.appRules(managedApp, apps: [managedApp]).contains { $0.kind == .app }, "Block direct Trash for a cask")
        try expect(managed.bodies(of: [managedApp], apps: [managedApp]).isEmpty && !managedApp.bodyMovable, "A cask is never moved in a batch")
        let catalog = CaskCatalog(prefixes: [prefix])
        // A cask can stage a folder beside its app links and installer.
        let pair = "pair-brew/Caskroom/pair/2.0/"
        try write("pair-brew/Caskroom/pair/.metadata/INSTALL_RECEIPT.json", Data(#"{"uninstall_artifacts":[]}"#.utf8))
        try write(pair + "Setup.pkg")
        try write(pair + "Extras/Other.app/Contents/Info.plist", plist)
        for name in ["First.app", "Middle.app", "Zed.app"] { try fm.createSymbolicLink(at: url(pair + name), withDestinationURL: app.url) }
        try expect(CaskCatalog(prefixes: [url("pair-brew")]).byPath[url(pair + "Extras/Other.app").resolvingSymlinksInPath().path]?.token == "pair",
                   "An app in a folder read after a cask's links and installer is still the cask's")
        // An app that updated itself can leave the receipt pointing at scripts that are gone.
        try write("script-brew/Caskroom/moved/.metadata/INSTALL_RECEIPT.json", Data("""
            {"uninstall_artifacts":[{"uninstall":[{"early_script":{"executable":"\(url("scripts/early.sh").path)","sudo":true},
            "script":"\(url("scripts/core.sh").path)","pkgutil":["org.example.moved"]}]}]}
            """.utf8))
        try write("scripts/early.sh")
        try write("scripts/core.sh")
        let scripted = CaskCatalog(prefixes: [url("script-brew")]).byPackage["org.example.moved"]!
        try expect(scripted.scripts.count == 2 && scripted.attention, "Uninstall scripts are read from both receipt forms")
        try expect(scripted.missingScripts.isEmpty && scripted.arguments == ["uninstall", "--cask", "moved"], "Scripts in place run as usual")
        try fm.removeItem(at: url("scripts/core.sh"))
        try expect(scripted.missingScripts == [url("scripts/core.sh").path] && scripted.arguments == ["uninstall", "--cask", "--force", "moved"],
                   "A missing script is skipped instead of stopping Homebrew halfway")
        try expect(CaskRunner.terminalScript(scripted).contains("'uninstall' '--cask' '--force' 'moved'") && scripted.command.contains("--force"),
                   "The terminal runs the command that was shown")
        try write("Extensions/1/com.vendor.app.driver.dext/Info.plist")
        try write("Extensions/2/com.vendor.filter.systemextension/Info.plist")
        try write("Extensions/3/com.other.driver.dext/Info.plist")
        try expect(systemExtensions(in: url("Extensions")).sorted() == ["com.other.driver", "com.vendor.app.driver", "com.vendor.filter"], "Installed system extensions")
        let unrelated = url("Other.app")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in ["org.example.package"] }, signing: { _ in nil }).channel == .brew, "Cask via pkg receipt")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in ["third.party.pkg"] }, signing: { _ in nil }).manual, "PKG routes to vendor")
        try write("Other.app/Contents/_MASReceipt/receipt")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in [] }, signing: { _ in nil }).channel == .store, "App Store receipt")
        let other = url("Direct.app")
        try expect(identifySource(other, catalog: catalog, pkg: { _ in [] }, signing: { _ in "Developer ID Application: Vendor" }).channel == .external, "Developer ID distribution")
        try expect(identifySource(other, catalog: catalog, pkg: { _ in [] }, signing: { _ in nil }).channel == .unknown, "Unattributed app")
        try expect(identifySource(URL(fileURLWithPath: "/System/Applications/Mail.app"), catalog: catalog).channel == .system, "System app")
        // Where the Safari link in /Applications ends once every link on the way is followed.
        try expect(identifySource(URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"), catalog: catalog,
                                  pkg: { _ in [] }, signing: { _ in nil }).channel == .system, "An app in the system cryptex is a system app")
        let oldStamp = Stamp(app.id)!
        do {
            let stale = CaskReview(app: managedApp, stamp: oldStamp, affectedApps: [], extras: [], missing: ["/gone.sh"])
            _ = try await managed.removeCask(stale) { _ in throw TestFailure(message: "A changed command ran without another review") }
            throw TestFailure(message: "A changed command was accepted")
        } catch is HouseError {}
        var mislabeled = found.first { $0.kind == .prefs }!
        mislabeled.kind = .cache
        let plan = CaskReview(app: managedApp, stamp: oldStamp, affectedApps: [app.name], extras: [mislabeled])
        let skipDirect = managed.moveToTrash(found.filter { $0.kind == .app }) { _ in throw HouseError("unexpected") }
        try expect(skipDirect.failed.count == 1 && skipDirect.moved.isEmpty, "An app newly managed by Homebrew cannot follow a stale direct-removal plan")
        do {
            _ = try await managed.removeCask(plan, permissions: recorder) { _ in throw HouseError("중단") }
            throw TestFailure(message: "A failed cask removal was reported as done")
        } catch let error as HouseError {
            try expect(resets == [appID, appID] && error.message.contains("중단") && error.message.contains("초기화했습니다"), "A failed cask removal says permissions were reset")
        }
        resets = []
        let caskReport = try await managed.removeCask(plan) { cask in
            let ordinary = Cask(token: cask.token, prefix: cask.prefix, attention: false, actions: [])
            try await CaskRunner.execute(ordinary)
            let script = url("shell-test/remove.command")
            try write("shell-test/remove.command", Data(CaskRunner.terminalScript(cask).utf8))
            let run = try runCommand(URL(fileURLWithPath: "/bin/bash"), [script.path])
            let status = try String(contentsOf: url("shell-test/status"), encoding: .utf8)
            try expect(run.code == 0 && status.trimmingCharacters(in: .whitespacesAndNewlines) == "0", "Terminal route and result propagation")
            try fm.moveItem(at: app.url, to: url("Removed-sample.app"))
        }
        try expect(caskReport.failed.count == 1 && caskReport.moved.isEmpty && fm.fileExists(atPath: mislabeled.id),
                   "Homebrew extras must still match the reviewed kind after uninstall")
        try fm.removeItem(at: url(staged + "/Sample.app"))
        do {
            _ = try managed.confirmedCask(for: managedApp, stamp: oldStamp)
            throw TestFailure(message: "A removed cask registration was accepted")
        } catch is HouseError {}
        try await MainActor.run {
            let domain = "DachsHouse.ThemeChecks" // Fixed name: cfprefsd rewrites the file after removal, so a UUID would pile up.
            let defaults = UserDefaults(suiteName: domain)!
            defaults.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
            defer { defaults.removePersistentDomain(forName: domain) }
            _ = NSApplication.shared
            let model = HouseModel(preferences: defaults)
            try expect(model.appearance == .system, "Follow system appearance initially")
            for mode in [AppearanceChoice.light, .dark, .system] {
                model.appearance = mode
                try expect(NSApp.appearance?.name == mode.native?.name, "Native appearance applies immediately")
                try expect(HouseModel(preferences: defaults).appearance == mode, "Restore selected appearance on launch")
            }
        }
        try await MainActor.run {
            let model = HouseModel(preferences: UserDefaults(suiteName: "DachsHouse.ThemeChecks")!)
            func entry(_ id: String, path: Bool = false, caution: String? = nil) -> StalePermission { .init(client: id, isPath: path, panes: [], caution: caution) }
            model.permissions = .ready([entry("a.b.one"), entry("a.b.two"), entry("a.b.doubt", caution: "?"), entry("/gone", path: true)], partial: false)
            model.checkedPermissions = ["a.b.one"]
            model.togglePermissions()
            try expect(model.checkedPermissions == ["a.b.one", "a.b.two"], "Selecting all skips doubtful entries and bare paths")
            model.checkedPermissions.insert("a.b.doubt")
            model.togglePermissions()
            try expect(model.checkedPermissions.isEmpty, "Selecting all again clears the selection")
        }
        // Switching pages must not start the heavy scan or drop what is listed.
        try await MainActor.run {
            let model = HouseModel(preferences: UserDefaults(suiteName: "DachsHouse.ThemeChecks")!)
            model.switchPage(.dev)
            try expect(!model.loading && model.scannedAt.isEmpty, "Opening the build page alone scans nothing")
            model.candidates = [built]
            model.checked = [built.id]
            model.forget([built.id])
            try expect(model.candidates.isEmpty && model.checked.isEmpty, "Moved files leave the list without a rescan")
            // Doubtful leftovers are picked one by one.
            func leftover(_ name: String, caution: String? = nil, changed: Int = 0) throws -> Candidate {
                var stamp = built.stamp
                stamp.seconds = changed
                return Candidate(url: base.appendingPathComponent("Library/Caches/" + name), title: name, owner: "캐시", kind: .leftover, stamp: stamp,
                                 size: try JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":5,"partial":false}"#.utf8)), origin: .leftover, group: name, caution: caution)
            }
            let calm = try leftover("calm"), flagged = try leftover("flagged", caution: "?"), today = try leftover("today", changed: Int(Date().timeIntervalSince1970))
            model.candidates = [calm, flagged, today]
            model.toggleSet(model.candidates)
            try expect(model.checked == [calm.id], "Selecting everything skips leftovers with a caution or a change today")
            model.toggle(flagged)
            try expect(model.checked == [calm.id, flagged.id], "A doubtful leftover can still be picked by itself")
            model.toggleSet(model.candidates)
            try expect(model.checked.isEmpty, "Clearing the selection clears those too")
            model.toggle(today)
            model.toggleSet([flagged, today])
            try expect(model.checked.isEmpty, "A group of doubtful rows can be cleared with its box")
            model.candidates = []
        }
        // Moving a downloaded copy into Applications
        func house(_ path: String, build: Int, bundle: String? = nil) throws {
            let info: [String: String] = ["CFBundleIdentifier": bundle ?? appID, "CFBundleVersion": String(build),
                                          "CFBundleShortVersionString": "0.0.\(build)", "CFBundlePackageType": "APPL"]
            try write(path + "/Contents/Info.plist", try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
        }
        try house("Downloads/DachsHouse.app", build: 5)
        try house("Installed/DachsHouse.app", build: 4)
        _ = try runCommand(URL(fileURLWithPath: "/usr/bin/xattr"), ["-w", "com.apple.quarantine", "0081;00000000;Safari;", url("Downloads/DachsHouse.app/Contents/Info.plist").path])
        let downloaded = Relocation(running: url("Downloads/DachsHouse.app"), home: base, applications: url("Installed"))
        try expect(downloaded.needed && !downloaded.leavesOriginal && !downloaded.installedIsCurrent, "A newer unpacked copy offers to replace the installed one")
        try expect(!Relocation(running: url("Applications/DachsHouse.app"), home: base, applications: url("Installed")).needed, "An installed copy stays put")
        try expect(Relocation(running: url("Downloads/DachsHouse 2.app"), home: base, applications: url("Installed")).destination == downloaded.destination,
                   "A second download replaces the installed app instead of joining it")
        var binned = [String]()
        try downloaded.perform { binned.append($0.path); try fm.moveItem(at: $0, to: url("Binned-" + UUID().uuidString)) }
        try expect(binned.count == 2 && binned[0].hasSuffix("/DachsHouse 0.0.4.app") && binned[0].hasPrefix(url("Installed/.DachsHouse-").path)
                   && binned[1] == url("Downloads/DachsHouse.app").path, "The old copy and the unpacked one go to the Trash")
        try expect(Relocation.buildNumber(url("Installed/DachsHouse.app")) == 5, "The new copy is in place")
        let mark = try runCommand(URL(fileURLWithPath: "/usr/bin/xattr"), ["-p", "com.apple.quarantine", url("Installed/DachsHouse.app/Contents/Info.plist").path])
        try expect(mark.code != 0, "The installed copy drops the download mark")
        try house("Downloads/DachsHouse.app", build: 3)
        try expect(Relocation(running: url("Downloads/DachsHouse.app"), home: base, applications: url("Installed")).installedIsCurrent, "An older download opens the installed copy instead")
        for (build, bundle) in [(5, appID), (7, "other.app"), (1, "other.app")] {
            try house("Installed/DachsHouse.app", build: build, bundle: bundle)
            try expect(downloaded.installedIsCurrent == (bundle == appID), "Do not reopen a different app with the same file name")
            do {
                try downloaded.perform { binned.append($0.path) }
                throw TestFailure(message: "A current or unrelated installation was replaced")
            } catch is HouseError {}
            try expect(binned.count == 2 && Relocation.buildNumber(downloaded.destination) == build,
                       "Do not move an unrelated or newer installation out of the way")
        }
        // Folder tidying
        let old = Date().addingTimeInterval(-3 * 86400)
        func aged(_ path: String, _ content: Data = Data(repeating: 7, count: 4096), at date: Date? = nil) throws {
            try write(path, content)
            try fm.setAttributes([.modificationDate: date ?? old], ofItemAtPath: url(path).path)
        }
        try expect(l.tidyRefusal(base) != nil && l.tidyRefusal(url("Library")) != nil && l.tidyRefusal(url(".claude")) != nil, "Home, Library and hidden folders cannot be tidied")
        try fm.createDirectory(at: url("Docs"), withIntermediateDirectories: true)
        try expect(l.tidyRefusal(url("Docs")) == nil, "An ordinary folder can be tidied")
        // Every Mac has this volume beside the one that holds the home folder.
        let elsewhere = URL(fileURLWithPath: "/System/Volumes/Preboot")
        try expect(Layout.moveRefusal(into: url("Docs"), from: [base]) == nil && Layout.moveRefusal(into: url("Docs"), from: [elsewhere, base]) == nil
                   && Layout.moveRefusal(into: elsewhere, from: []) == nil, "Files can move into a folder on their own disk")
        try expect(Layout.moveRefusal(into: elsewhere, from: [base])?.hasPrefix(Layout.otherVolume) == true, "A folder on another disk is refused when it is chosen, not file by file later")
        try expect(RuleCondition(.name, .contains, "가").givesWord && !RuleCondition(.name, .lacks, "가").givesWord && !RuleCondition(.tag, .isNot, "가").givesWord
                   && !RuleCondition(.ext, .is, "pdf").givesWord && !RuleCondition(.source, .exists).givesWord, "Only a word that was found can name a folder")
        let same = Data(repeating: 42, count: 200_000)
        try aged("Downloads/report.pdf", same)
        try aged("Docs/report.pdf", same)
        try aged("Docs/sub/report (1).pdf", same)
        var near = same; near[199_999] = 1
        try aged("Docs/near.pdf", near)
        try aged("Docs/.hidden/report.pdf", same)
        try aged("Docs/repo/report.pdf", same)
        try fm.createDirectory(at: url("Docs/repo/.git"), withIntermediateDirectories: true)
        try aged("Docs/Bundle.app/Contents/report.pdf", same)
        try aged("Docs/linked.pdf", same)
        try fm.linkItem(at: url("Docs/linked.pdf"), to: url("Docs/linked again.pdf"))
        try fm.createSymbolicLink(at: url("Docs/link.pdf"), withDestinationURL: url("Docs/report.pdf"))
        var tidy = TidySettings()
        tidy.minimum = 1
        let tidyRoots = [url("Downloads"), url("Docs")]
        let dupes = l.tidyGroups(.duplicates, roots: tidyRoots, settings: tidy)
        try expect(dupes.count == 1 && Set(dupes[0].files.map { String($0.id.dropFirst(base.path.count + 1)) }) == ["Downloads/report.pdf", "Docs/report.pdf", "Docs/sub/report (1).pdf"],
                   "Identical files are found; a one-byte difference, hidden folders, repositories, packages, links and hard links are not")
        try expect(dupes[0].keepers.map(\.id) == [url("Docs/report.pdf").path], "The copy outside Downloads without a copy mark stays")
        try expect(l.tidyRefusal(url("Docs/Bundle.app/Contents")) != nil && l.tidyRefusal(url("Docs/repo")) != nil,
                   "Choosing a managed folder directly cannot bypass traversal exclusions")
        try aged("Oldest/report.pdf", same)
        try aged("Oldest/report (1).pdf", same, at: old.addingTimeInterval(-3600))
        try expect(l.keepOrder(l.tidyFiles([url("Oldest")], recursive: false), .oldest).first?.name == "report (1).pdf",
                   "Explicit oldest policy outranks a copy suffix")
        try aged("Incoming/big.zip", Data())
        try aged("Incoming/big.zip.part")
        try aged("Incoming/done.zip")
        try aged("Incoming/disk.iso")
        try aged("Incoming/disk.iso.aria2")
        try aged("Incoming/film.mkv.!qB")
        try aged("Incoming/setup.dmg.fdmdownload")
        try expect(l.tidyFiles([url("Incoming")], recursive: false).map(\.name) == ["done.zip"],
                   "A download in progress, whichever app is fetching it, and the file that holds its name are left alone")
        try aged("Sizes/small.bin", Data(repeating: 1, count: 10))
        try aged("Sizes/deep/big.bin", Data(repeating: 1, count: 5000))
        let everyFile = l.tidyFiles([url("Sizes")], recursive: true)
        let walked = l.tidyFiles([url("Sizes")], recursive: true) { $0.st_size >= 5000 }
        try expect(everyFile.count == 2 && walked.map(\.name) == ["big.bin"] && walked[0].id == everyFile.first { $0.name == "big.bin" }?.id,
                   "Dropping files while walking lists the same ones as filtering afterwards")
        let halted = TidyStop()
        halted.set()
        try expect(contentDigest(dupes[0].files[0]) != nil && contentDigest(dupes[0].files[0], stop: halted) == nil
                   && l.tidyGroups(.duplicates, roots: tidyRoots, settings: tidy, stop: halted).isEmpty
                   && l.tidyFiles(tidyRoots, recursive: true, stop: halted).isEmpty,
                   "A scan that was stopped reads nothing more and calls nothing a copy")
        try write("Exclusive/a", Data("a".utf8))
        try write("Exclusive/b", Data("b".utf8))
        try expect((try? renameExclusive(url("Exclusive/a"), url("Exclusive/b"))) == nil && fm.fileExists(atPath: url("Exclusive/a").path)
                   && (try? Data(contentsOf: url("Exclusive/b"))) == Data("b".utf8), "A move never replaces a file that is already there")
        let dupItems = dupes[0].removable.map { TidyItem(file: $0, check: .duplicate(keeper: dupes[0].keepers[0], digest: dupes[0].digest!), action: .trash) }
        var binnedTidy = [String]()
        let keeperChanged = try { () throws -> TidyReport in
            try fm.setAttributes([.modificationDate: old.addingTimeInterval(60)], ofItemAtPath: url("Docs/report.pdf").path)
            defer { try? fm.setAttributes([.modificationDate: old], ofItemAtPath: url("Docs/report.pdf").path) }
            return l.applyTidy(dupItems, settings: tidy, roots: tidyRoots) { binnedTidy.append($0.path) }
        }()
        try expect(keeperChanged.trashed.isEmpty && binnedTidy.isEmpty, "Copies stay when the kept file changed after the scan")
        let withKeeper = dupItems + [TidyItem(file: dupes[0].keepers[0], check: .duplicate(keeper: dupes[0].removable[0], digest: dupes[0].digest!), action: .trash)]
        let allCopies = l.applyTidy(withKeeper, settings: tidy, roots: tidyRoots) { binnedTidy.append($0.path) }
        try expect(allCopies.trashed.isEmpty && binnedTidy.isEmpty, "Every copy of a file is never trashed at once")
        let outside = l.applyTidy(dupItems, settings: tidy, roots: [url("Docs")]) { binnedTidy.append($0.path) }
        try expect(outside.trashed.count == 1 && binnedTidy == [url("Docs/sub/report (1).pdf").path], "Only files in the folders still turned on are touched")
        // Docs is on and Docs/sub, listed on its own, is switched off.
        let subOff: Set<String> = [url("Docs/sub").path]
        let aroundSub = l.tidyGroups(.duplicates, roots: tidyRoots, settings: tidy, off: subOff)
        try expect(aroundSub.count == 1 && Set(aroundSub[0].files.map(\.id)) == [url("Downloads/report.pdf").path, url("Docs/report.pdf").path]
                   && l.tidyGroups(.large, roots: tidyRoots, settings: { var s = tidy; s.largeMinimum = 1; return s }(), off: subOff)
                       .allSatisfy { !$0.files[0].id.hasPrefix(url("Docs/sub").path + "/") },
                   "A folder switched off inside one that is on is not walked into")
        binnedTidy = []
        let keptOff = l.applyTidy(dupItems, settings: tidy, roots: tidyRoots, off: subOff) { binnedTidy.append($0.path) }
        try expect(binnedTidy == [url("Downloads/report.pdf").path] && keptOff.failed.count == 1,
                   "Its files stay even when a list made earlier still holds them, and the others still move")
        binnedTidy = []
        _ = l.applyTidy(dupItems, settings: tidy, roots: [url("Downloads"), url("Docs/sub")], off: [url("Docs").path]) { binnedTidy.append($0.path) }
        try expect(Set(binnedTidy) == [url("Downloads/report.pdf").path, url("Docs/sub/report (1).pdf").path],
                   "The nearest listed folder decides: one that is on inside one that is off is still tidied")
        binnedTidy = []
        let disappearing = l.applyTidy(dupItems, settings: tidy, roots: tidyRoots) { _ in
            try fm.moveItem(at: url("Docs/report.pdf"), to: url("shelved.pdf"))
        }
        try fm.moveItem(at: url("shelved.pdf"), to: url("Docs/report.pdf"))
        try expect(disappearing.trashed.count == 1 && disappearing.failed.first?.contains("남길 파일") == true,
                   "Recheck the keeper between copies even when its digest was cached")
        // Versions
        let matcher = tidy.versions
        for (a, b) in [("보고서 v2.docx", "보고서.docx"), ("보고서_최종.docx", "보고서.docx"), ("보고서최종2.docx", "보고서.docx"), ("Plan-final.key", "plan.key"),
                       ("Plan copy 2.key", "plan.key"), ("견적서 (3).xlsx", "견적서.xlsx"), ("견적서(수정본).xlsx", "견적서.xlsx")] {
            try expect(matcher.name(a)?.key == b && matcher.name(a)?.marked == true, "Version mark in " + a)
        }
        try expect(matcher.name("보고서_최종.docx".decomposedStringWithCanonicalMapping)?.key == "보고서.docx", "Decomposed Korean names, as macOS returns them")
        try expect(RuleCondition(.name, .contains, "견적서").words == ["견적서"] && RuleCondition(.name, .prefix, "견적".decomposedStringWithCanonicalMapping).words == ["견적"], "Rule words compare composed")
        for name in ["회의록 0105.docx", "Seafinal.txt", "IMG_0001 (1).jpg", "v2.txt", "2024 (1).pdf", "photocopy.pdf", "Microscopy.pdf"] {
            try expect(matcher.name(name)?.marked != true, "No version mark in " + name)
        }
        try expect(VersionMatcher(words: ["검토"]).name("기획안_검토.pages")?.key == "기획안.pages" && TidySettings().versions.name("기획안_검토.pages")?.marked == false, "Version words are the user's")
        for (name, day) in [("Docs/plan.docx", 9.0), ("Docs/plan v2.docx", 5), ("Docs/plan_최종.docx", 2), ("Docs/sub/plan v3.docx", 1), ("Docs/회의록 0105.docx", 4), ("Docs/회의록 0112.docx", 3)] {
            try aged(name, Data(name.utf8), at: Date().addingTimeInterval(-day * 86400))
        }
        let families = l.tidyGroups(.versions, roots: [url("Docs")], settings: tidy)
        try expect(families.count == 1 && families[0].files.count == 3 && families[0].keepers.map(\.name) == ["plan_최종.docx"],
                   "Versions in one folder group, the newest stays, dated notes and other folders stay apart")
        let versionItems = families[0].removable.map { TidyItem(file: $0, check: .version(keeper: families[0].keepers[0], key: families[0].key!), action: .move(l.backupFolder(for: $0, tidy)!)) }
        let backedUp = l.applyTidy(versionItems, settings: tidy, roots: [url("Docs")])
        try expect(backedUp.moved.count == 2 && fm.fileExists(atPath: url("Docs/이전 버전/plan v2.docx").path) && fm.fileExists(atPath: url("Docs/plan_최종.docx").path),
                   "Older versions move into the backup folder beside them")
        try expect(l.tidyGroups(.versions, roots: [url("Docs")], settings: tidy).isEmpty, "The backup folder is not scanned again")
        let restoredVersions = TidyLog.undo(backedUp.moved)
        try expect(restoredVersions.restored.count == 2 && fm.fileExists(atPath: url("Docs/plan v2.docx").path), "Moves can be put back")
        var asTrash = tidy
        asTrash.versionAction = .trash
        let wrongWay = l.applyTidy(versionItems, settings: asTrash, roots: [url("Docs")])
        try expect(wrongWay.moved.isEmpty && wrongWay.failed.count == 2, "A plan made for another action is refused")
        var overlapping = tidy
        overlapping.versionAction = .backupCentral
        for central in ["Docs", "Archive"] {
            overlapping.central = url(central).path
            try fm.createDirectory(at: url(central), withIntermediateDirectories: true)
            let place = l.backupFolder(for: versionItems[0].file, overlapping)
            try expect((place == nil) == (central == "Docs"), "A backup place that holds the file is refused, one outside is used")
        }
        var unavailable = tidy
        unavailable.versionAction = .backupCentral
        unavailable.central = url("Missing").path
        let stalePlan = versionItems.map { TidyItem(file: $0.file, check: $0.check, action: .trash) }
        let refusedTrash = l.applyTidy(stalePlan, settings: unavailable, roots: [url("Docs")]) { binnedTidy.append($0.path) }
        try expect(refusedTrash.failed.count == 2 && binnedTidy.isEmpty, "A missing backup location never authorizes Trash")
        // Sorting by rules made from menus
        func file(_ path: String) -> TidyFile { l.tidyFiles([url(path).deletingLastPathComponent()], recursive: false).first { $0.id == url(path).path }! }
        try aged("Inbox/photo.JPG")
        try aged("Inbox/스크린샷 2026-12-01.png")
        try aged("Inbox/견적서_A사.pdf")
        try aged("Inbox/big.mov", Data(repeating: 1, count: 2_000_000))
        try aged("Inbox/notes.unknownext")
        try aged("Inbox/fresh.pdf", at: Date())
        try aged("Inbox/이미지/photo.JPG")
        try aged("Inbox/.secret.pdf")
        let receipt = RuleCondition(.name, .contains, "영수증, 견적서")
        let photo = FileContext(file("Inbox/photo.JPG"))
        try expect(!RuleCondition(.ext, .isNot, " , .").matches(photo) && !RuleCondition(.kind, .isNot, "unknown").matches(photo)
                   && RuleCondition(.ext, .isNot, ".pdf").matches(photo), "Unfinished exclusions must not select every file")
        try expect(receipt.matches(FileContext(file("Inbox/견적서_A사.pdf"), sources: [], tags: [])) && !receipt.matches(FileContext(file("Inbox/photo.JPG"), sources: [], tags: [])), "Name contains any of the words")
        try expect(RuleCondition(.kind, .is, "이미지").matches(FileContext(file("Inbox/photo.JPG"), sources: [], tags: [])) && RuleCondition(.kind, .isNot, "문서").matches(FileContext(file("Inbox/photo.JPG"), sources: [], tags: [])), "Kind from a menu")
        try expect(RuleCondition(.size, .over, number: 1).matches(FileContext(file("Inbox/big.mov"), sources: [], tags: [])) && !RuleCondition(.size, .over, number: 1).matches(FileContext(file("Inbox/photo.JPG"), sources: [], tags: [])), "Size in MB")
        try expect(RuleCondition(.source, .contains, "kakao").matches(FileContext(file("Inbox/photo.JPG"), sources: ["https://talk.kakao.com/x"], tags: [])), "Where the file came from")
        try expect(!SortRule(name: "빈 규칙", conditions: [], folder: "x").matches(FileContext(file("Inbox/photo.JPG"), sources: [], tags: [])), "A rule without conditions takes nothing")
        // Rules for several clients whose files share one Downloads folder
        try aged("Biz/가나상사_견적서_20261208.pdf")
        try aged("Biz/다라물산 계약서.hwp")
        try aged("Biz/고객사_보고서.xlsx")
        try aged("Biz/메모.txt")
        var biz = TidySettings()
        biz.sortTargets = [url("Biz").path]
        biz.rules.insert(RuleTemplate.business.rule, at: 0)
        biz.rules[0].conditions[0].text = "가나상사, 다라물산"
        var byPrefix = RuleTemplate.prefix.rule
        byPrefix.conditions = [RuleCondition(.ext, .is, "xlsx")]
        biz.rules.insert(byPrefix, at: 1)
        func placed(_ s: TidySettings, _ dir: String) -> [String: String] {
            Dictionary(uniqueKeysWithValues: l.tidyGroups(.sort, roots: [url(dir)], settings: s).flatMap { g in
                g.files.map { ($0.name.precomposedStringWithCanonicalMapping, String(g.destination!.path.dropFirst(url(dir).path.count + 1)).precomposedStringWithCanonicalMapping) }
            })
        }
        try expect(placed(biz, "Biz") == ["가나상사_견적서_20261208.pdf": "가나상사/문서", "다라물산 계약서.hwp": "다라물산/문서", "고객사_보고서.xlsx": "고객사", "메모.txt": "문서"],
                   "One rule sorts every client by the word it found; a name part makes a folder; the rest fall to the kind rules")
        var lower = biz
        lower.rules.append(lower.rules.removeFirst())
        try expect(placed(lower, "Biz")["가나상사_견적서_20261208.pdf"] == "문서", "Rules above win: priority is the order")
        var dated = biz
        var month = FolderSegment(.date)
        month.dateSource = .inName
        month.dateStyle = .korean
        dated.rules[0].segments = [FolderSegment(.word), month]
        try expect(placed(dated, "Biz")["가나상사_견적서_20261208.pdf"] == "가나상사/2026년 12월" && placed(dated, "Biz")["다라물산 계약서.hwp"] == "문서",
                   "A date taken from the name; a file without one goes to the next rule")
        let day = dateInName("견적서_20261208.pdf")!
        try expect(DateStyle.nested.parts(day) == ["2026", "12"] && DateStyle.quarter.parts(day) == ["2026년 4분기"] && DateStyle.compact.parts(day) == ["202612"], "Date formats")
        try expect(dateInName("보고서 261208.hwp").map { DateStyle.day.parts($0) } == ["2026-12-08"] && dateInName("회의록 2026-03.docx").map { DateStyle.yearMonth.parts($0) } == ["2026-03"], "Dates written in names")
        try expect(dateInName("견적서 1234.pdf") == nil && dateInName("IMG_99999999.jpg") == nil, "Numbers that are not dates")
        for (name, day) in [("견적서 191105.pdf", "2019-11-05"), ("보고서_200512_최종.hwp", "2020-05-12"), ("회의록 202612.docx", "2026-12-01"), ("홍길동 850315.pdf", "1985-03-15"),
                            ("급여 2026년 12월.pdf", "2026-12-01"), ("회의록 26년 3월 9일.docx", "2026-03-09"), ("회의록 2026.12.8.docx", "2026-12-08"), ("기록 2026-12 3차.txt", "2026-12-01"),
                            ("회의록 2026.1.8.docx", "2026-01-08"), ("공문(2026. 1. 8.).hwp", "2026-01-08"), ("사진 2026-1-15 (2).zip", "2026-01-15"),
                            ("급여 2026년 12월.pdf".decomposedStringWithCanonicalMapping, "2026-12-01")] {
            try expect(dateInName(name).map { DateStyle.day.parts($0) } == [day], "Date in " + name)
        }
        try expect(dateInName("2026년 13월.pdf") == nil && dateInName("3년 5월분.pdf") == nil && dateInName("2026.1 초안.pdf") == nil && dateInName("2026.2.30.pdf") == nil,
                   "Dates need a real day, month and year")
        try expect(dateInName("보고서 20260229.pdf") == nil && dateInName("보고서 20240229.pdf") != nil,
                   "Invalid calendar dates do not roll over to the next month")
        // Word lists are picked or pasted rather than typed one by one
        try expect(RuleCondition.adding("다라물산\n마바건설\t사아테크; 가나상사", to: "가나상사") == "가나상사, 다라물산, 마바건설, 사아테크", "Pasted lists split on lines, tabs and semicolons; repeats dropped")
        try expect(RuleCondition.adding("KAKAO", to: "kakao") == "kakao" && RuleCondition.adding("", to: " , ") == "", "Repeats are found regardless of case; blanks vanish")
        try expect(RuleCondition.removing("마바건설", from: "가나상사, 마바건설, 사아테크") == "가나상사, 사아테크", "A chip comes out of the list")
        let clientNames = ["가나상사_견적서_20261208.pdf", "가나상사_계약서_v2.hwp", "가나상사 가나상사 회의록.docx", "다라물산_견적서.xlsx", "스크린샷 2026-12-08.png", "IMG_0001 (1).jpg", "보고서_최종.docx"]
        let suggested = WordSuggestions.names(clientNames.map { $0.decomposedStringWithCanonicalMapping })
        try expect(suggested.first == WordCount(word: "가나상사", count: 3) && suggested.contains(WordCount(word: "견적서", count: 2)) && suggested.contains(WordCount(word: "다라물산", count: 1)),
                   "Suggested words count each file once, most common first, whatever form the name came in")
        try expect(!suggested.contains { ["v2", "20261208", "스크린샷", "최종", "IMG", "0001", "2026", "1"].contains($0.word) }, "Numbers, versions and filler are not suggested")
        let mailed = { FileContext(file("Biz/메모.txt"), sources: ["https://www.mail.naver.com/read/1"], tags: []) }
        let fromSites = WordSuggestions.sites([mailed(), mailed(), FileContext(file("Biz/메모.txt"), sources: [], tags: [])])
        try expect(fromSites == [WordCount(word: "mail.naver.com", count: 2)] && WordSuggestions.extensions([FileContext(file("Biz/메모.txt"), sources: [], tags: [])]) == [WordCount(word: "txt", count: 1)], "Sites and extensions to pick from")
        try expect(FolderSegment.clean("A/B: 사업") == "A-B- 사업" && FolderSegment.clean("..숨김") == "숨김" && FolderSegment.clean("   ") == nil, "Folder names made from file text are safe")
        let memo = file("Biz/메모.txt")
        let tagged = FileContext(memo, sources: ["https://www.mail.naver.com/read/1"], added: Date().addingTimeInterval(-40 * 86400), tags: ["중요"])
        try expect(RuleCondition(.tag, .is, "중요, 보관").matches(tagged) && tagged.word == "중요" && !RuleCondition(.tag, .missing).matches(tagged), "Finder tags")
        try expect(RuleCondition(.added, .over, number: 30).matches(tagged) && !RuleCondition(.added, .under, number: 30).matches(tagged), "Days since the file arrived")
        try expect(FolderSegment(.site).resolve(tagged, rule: "x") == ["mail.naver.com"] && RuleCondition(.source, .exists).matches(tagged), "The site a file came from")
        try expect(RuleCondition(.nameDate, .exists).matches(FileContext(file("Biz/가나상사_견적서_20261208.pdf"))) && RuleCondition(.nameDate, .missing).matches(tagged), "Whether a name holds a date")
        let legacy = #"{"name":"월별 문서","on":true,"matchAll":true,"conditions":[],"folder":"문서","byMonth":true}"#
        let migrated = try JSONDecoder().decode(SortRule.self, from: Data(legacy.utf8))
        try expect(migrated.segments.map(\.kind) == [.text, .date] && migrated.segments[0].text == "문서", "Rules saved before folder steps still load")
        var sorting = TidySettings()
        sorting.sortTargets = [url("Inbox").path]
        sorting.rules.insert(SortRule(name: "견적서", conditions: [receipt], folder: "영수증"), at: 0)
        let sorted = l.tidyGroups(.sort, roots: [url("Inbox")], settings: sorting)
        let placed = Dictionary(uniqueKeysWithValues: sorted.flatMap { g in g.files.map { ($0.name, g.destination!.lastPathComponent) } })
        try expect(placed == ["photo.JPG": "이미지", "스크린샷 2026-12-01.png": "스크린샷", "견적서_A사.pdf": "영수증", "big.mov": "동영상", "fresh.pdf": "문서"],
                   "First matching rule wins; unmatched, hidden and already sorted files stay")
        sorting.others = true
        try expect(l.tidyGroups(.sort, roots: [url("Inbox")], settings: sorting).contains { $0.files.contains { $0.name == "notes.unknownext" } && $0.destination!.lastPathComponent == "기타" }, "Unmatched files go to 기타 when asked")
        sorting.others = false
        let sortItems = sorted.flatMap { g in g.files.map { TidyItem(file: $0, check: .sort(destination: g.destination!), action: .move(g.destination!)) } }
        var changedRules = sorting
        changedRules.rules.removeFirst()
        let outdatedRun = l.applyTidy(sortItems, settings: changedRules, roots: [url("Inbox")])
        try expect(!outdatedRun.moved.contains { $0.from.hasSuffix("견적서_A사.pdf") } && outdatedRun.failed.contains { $0.contains("견적서") }, "A file whose rule changed after the scan stays")
        _ = TidyLog.undo(outdatedRun.moved)
        let sortRun = l.applyTidy(sortItems, settings: sorting, roots: [url("Inbox")])
        try expect(fm.fileExists(atPath: url("Inbox/이미지/photo 2.JPG").path) && Data(repeating: 7, count: 4096) == (try? Data(contentsOf: url("Inbox/이미지/photo.JPG"))),
                   "An existing name is never replaced")
        try expect(sortRun.failed.contains { $0.contains("fresh.pdf") && $0.contains("방금") } && fm.fileExists(atPath: url("Inbox/fresh.pdf").path), "A file changed minutes ago stays")
        try aged("Inbox/blocker.pdf")
        let undoBlocked = TidyLog.undo(sortRun.moved.filter { $0.from.hasSuffix("견적서_A사.pdf") })
        let blocked = TidyLog.undo(sortRun.moved.filter { $0.from.hasSuffix("big.mov") }.map { m in TidyMove(from: url("Inbox/blocker.pdf").path, to: m.to, device: m.device, inode: m.inode, seconds: m.seconds, nanos: m.nanos) })
        try expect(undoBlocked.restored.count == 1 && blocked.restored.isEmpty && blocked.failed.first?.contains("같은 이름") == true, "Undo never replaces a file that took the old name")
        // A file moved twice keeps its first move in the log while the second one cannot be put back
        try aged("Twice/A/x.pdf")
        try fm.createDirectory(at: url("Twice/B"), withIntermediateDirectories: true)
        try fm.createDirectory(at: url("Twice/C"), withIntermediateDirectories: true)
        func hop(_ from: String, _ to: String) throws -> TidyMove {
            try renameExclusive(url(from), url(to))
            guard let s = Stamp(url(to).path) else { throw HouseError("moved file not found") }
            return TidyMove(from: url(from).path, to: url(to).path, device: s.device, inode: s.inode, seconds: s.seconds, nanos: s.nanos)
        }
        let first = try hop("Twice/A/x.pdf", "Twice/B/x.pdf"), second = try hop("Twice/B/x.pdf", "Twice/C/x.pdf")
        try aged("Twice/B/x.pdf")
        let stuck = TidyLog.undo([second]), firstTry = TidyLog.undo([first])
        try expect(stuck.restored.isEmpty && TidyLog.unrestored([second], restored: stuck.restored, movedOn: []).count == 1,
                   "A move that cannot be put back yet stays in the log")
        try expect(firstTry.restored.isEmpty && fm.fileExists(atPath: url("Twice/C/x.pdf").path) &&
                   TidyLog.unrestored([first], restored: firstTry.restored, movedOn: [second.from]).count == 1,
                   "An earlier move of the same file stays in the log while the later one is still there")
        try expect(TidyLog.unrestored([first], restored: firstTry.restored, movedOn: []).isEmpty, "A move whose file is gone for good is dropped")
        try fm.removeItem(at: url("Twice/B/x.pdf"))
        try expect(TidyLog.undo([second]).restored.count == 1 && TidyLog.undo([first]).restored.count == 1 &&
                   fm.fileExists(atPath: url("Twice/A/x.pdf").path), "Once the name is free, both moves are put back in turn")
        // Automatic sorting
        try aged("Auto/a.pdf")
        try aged("Auto/b.pdf", at: Date().addingTimeInterval(-1200))
        var auto = TidySettings()
        auto.sortTargets = [url("Auto").path]
        try expect(!auto.autoDue() && { var on = auto; on.autoSort = 6; return on.autoDue() }(), "Sorting runs by itself only when the user turned it on")
        var dueLater = auto
        dueLater.autoSort = 6
        dueLater.lastAuto = Date().addingTimeInterval(-3600)
        try expect(!dueLater.autoDue(), "An automatic run waits for its interval")
        dueLater.lastAuto = Date().addingTimeInterval(30 * 86400)
        try expect(dueLater.autoDue(), "A run recorded while the clock was ahead does not block the next ones")
        let early = l.autoSort(auto)
        try expect(early.moved.isEmpty && early.failed.isEmpty && fm.fileExists(atPath: url("Auto/a.pdf").path), "A file with an old date that arrived just now waits an hour")
        let unknown = l.autoSort(auto, arrived: { _ in nil })
        try expect(unknown.moved.isEmpty && fm.fileExists(atPath: url("Auto/a.pdf").path), "A file whose arrival time cannot be read may have arrived just now, and waits")
        let settled = { (_: TidyFile) -> Date? in .distantPast } // Every fixture arrived just now.
        let autoRun = l.autoSort(auto, arrived: settled)
        try expect(autoRun.moved.count == 1 && fm.fileExists(atPath: url("Auto/문서/a.pdf").path) && fm.fileExists(atPath: url("Auto/b.pdf").path) && autoRun.trashed.isEmpty,
                   "An automatic run moves settled files only and never uses the Trash")
        try aged("Other/keep.txt")
        try fm.createSymbolicLink(at: url("Auto/Link"), withDestinationURL: url("Other"))
        try aged("Auto/resume.pdf")
        auto.rules = [SortRule(name: "Nested", conditions: [RuleCondition(.any, .is)], folder: "Link/New")]
        let linked = l.autoSort(auto, arrived: settled)
        try expect(linked.moved.isEmpty && !linked.failed.isEmpty && !fm.fileExists(atPath: url("Other/New").path),
                   "No directories are created through a link in the sort destination")
        try aged("Return/sub/item.pdf")
        var back = TidySettings()
        back.sortTargets = [url("Return/sub").path]
        back.rules = [SortRule(name: "Transfer", conditions: [RuleCondition(.any, .is)], folder: "Stored")]
        back.rules[0].destination = url("Other").path
        let moved = l.autoSort(back, arrived: settled)
        try fm.moveItem(at: url("Return"), to: url("ElsewhereReturn"))
        try fm.createSymbolicLink(at: url("Return"), withDestinationURL: url("ElsewhereReturn"))
        let redirected = TidyLog.undo(moved.moved)
        try expect(redirected.failed.count == 1 && fm.fileExists(atPath: url("Other/Stored/item.pdf").path),
                   "Undo refuses a link anywhere in the original folder path")
        let logFile = url("TestLog/tidy-log.json")
        var log = TidyLog.read(from: logFile)
        log.add(TidyBatch(date: Date(), auto: false, moves: moved.moved))
        try log.write(to: logFile)
        try expect(TidyLog.read(from: logFile).batches.first?.moves.first?.from == moved.moved.first?.from,
                   "Initialize a missing log and restore its moves")
        let damagedLog = Data("incomplete log".utf8)
        try damagedLog.write(to: logFile)
        var unreadable = TidyLog.read(from: logFile)
        unreadable.add(TidyBatch(date: Date(), auto: true, moves: moved.moved))
        try expect(unreadable.readError != nil && (try? unreadable.write(to: logFile)) == nil &&
                   (try? Data(contentsOf: logFile)) == damagedLog, "Never replace an unreadable undo log")
        // Saved settings survive a bad field
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sorting)) as! [String: Any]
        var damaged = saved
        damaged["keep"] = "no such policy"
        damaged["versionKeep"] = 0
        let reread = try JSONDecoder().decode(TidySettings.self, from: JSONSerialization.data(withJSONObject: damaged))
        try expect(reread.keep == .place && reread.versionKeep == 1 && reread.rules == sorting.rules && reread.sortTargets == sorting.sortTargets, "One bad saved value keeps the rest")
        var newBackup = sorting
        newBackup.backupName = "Archive"
        try expect(newBackup.needsRescan(.duplicates, since: sorting) && newBackup.needsRescan(.versions, since: sorting)
                   && !newBackup.needsRescan(.sort, since: sorting), "Both recursive scans exclude the current backup folder")
        try await MainActor.run {
            let model = HouseModel(preferences: UserDefaults(suiteName: "DachsHouse.ThemeChecks")!)
            model.switchPage(.tidy)
            try expect(!model.loading && model.tidyBusy.isEmpty && model.tidyScanned.isEmpty, "Opening the tidy page alone scans nothing")
        }
        try checkTools(in: url("Tools"))
        try checkReports(in: url("Reports"))
        try checkToolStorage(in: url("ToolStorage"))
        try checkFreeSpace()
        print("PASS — error reports, simulator and model sizes, and space macOS can free.")
        try await checkFileTools(in: url("FileTools"))
        try await checkRefresh(in: url("Refresh"))
        try await checkBattery()
        try await checkMemory()
        try checkLifecycle()
        try checkAppResources(in: url("ResourceTest"))
        try await checkMenuOptions()
        try checkActivity()
        try checkAwake()
        try await checkDiagnostics()
        try await checkHardware()
        try checkSpaceHistory()
        try await checkCare(in: url("Care"))
        print("PASS — backups, drive history, storage alerts, weekly report, app updates, startup, transfers and developer tools.")
        print("PASS — inventory, exact matching, app failure ordering, AI isolation, active history, link replacement, orphan checks, native Trash, folder deltas, persistence, disk capacity, install sources, Homebrew removal, theme switching and persistence, theme colors, permission cleanup, moving into Applications, folder tidying, battery monitoring, charge limits, Mac overview, memory statistics, history, alerts, app protection, network, diagnostics, cores, graphics and drives, space history, widgets and keeping the Mac awake.")
        if CommandLine.arguments.contains("--audit") {
            let real = Layout()
            let found = real.inventory()
            print("Install channels: " + Channel.allCases.map { c in c.rawValue + "=" + String(found.filter { $0.source.channel == c }.count) }.joined(separator: ", "))
            for name in ["Pages", "Karabiner-Elements", "iTerm", "AppCleaner"] {
                if let item = found.first(where: { $0.name == name || $0.url.deletingPathExtension().lastPathComponent == name }) {
                    print(item.name, item.source.channel.rawValue, item.source.action)
                }
            }
            let ai = real.aiRules().compactMap { $0.item() }
            let left = real.leftovers(apps: found)
            print("Leftovers by place: " + Dictionary(grouping: left, by: \.owner).map { $0.key + "=" + String($0.value.count) }.sorted().joined(separator: ", "))
            if CommandLine.arguments.contains("--names") {
                for rule in left.sorted(by: { $0.owner + $0.title < $1.owner + $1.title }) { print("  " + rule.owner + "  " + rule.title + "  — " + (rule.reason ?? "?") + (rule.caution.map { "  [" + $0 + "]" } ?? "")) }
            }
            // What an installed app would take with it beyond the folders named after its own ID.
            let extras = found.flatMap { app in
                real.appRules(app, apps: found).filter { ($0.title.hasPrefix("확장") || $0.title.hasPrefix("IDE") || ["웹 보기 캐시", "내려받은 업데이트", "오류 기록"].contains($0.title)) && $0.currentStamp() != nil }
                    .map { (app.name, $0) }
            }
            print("Files tied to an app by its helpers, manifests and web caches: \(extras.count) for \(Set(extras.map(\.0)).count) apps")
            if CommandLine.arguments.contains("--names") {
                for (name, rule) in extras { print("  " + name + "  " + rule.title + "  — " + shortPath(rule.url)) }
            }
            print("Read-only audit: \(found.count) apps, AppCleaner found: \(found.contains { $0.bundle == "net.freemacsoft.AppCleaner" }), \(ai.count) AI entries, \(ai.filter { $0.kind == .history }.count) history entries.")
        }
    }
}
