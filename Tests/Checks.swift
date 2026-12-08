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
        let app = apps[0]
        try write("Library/Caches/" + appID + "/old")
        try write("Library/Caches/" + appID + "-other/keep")
        try write("Library/Preferences/" + appID + ".plist")
        let found = l.appRules(app, apps: apps).compactMap { $0.item() }
        try expect(Set(found.map(\.kind)) == Set([.app, .cache, .prefs]), "Exact bundle mapping")
        try expect(l.appRules(app, apps: [app, app]).count == 1, "Shared profile protection")
        let failed = l.moveToTrash(found) { _ in throw TestFailure(message: "Injected rejection") }
        try expect(failed.failed.count == found.count && failed.moved.isEmpty, "Failed app removal preserves its data")
        // Permissions of an app being removed
        var resets = [String]()
        let recorder = PermissionReset { resets.append($0) }
        let body = found.filter { $0.kind == .app }
        _ = l.moveToTrash(body) { _ in }
        try expect(resets.isEmpty, "Permissions stay unless asked")
        let cleared = l.moveToTrash(body, permissions: recorder) { _ in try expect(resets == [appID], "Reset while the app is still in place") }
        try expect(resets == [appID] && cleared.moved.count == 1 && cleared.notes.first?.contains("초기화했어요") == true, "Reset permissions along with the app")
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
        try expect(stale.first { $0.client == lost }!.caution == nil && stale.first { $0.client == "org.dachshouse.sibling" }!.caution != nil, "Flag permissions whose vendor still has an app")
        var asked = [String]()
        let idle = l.clearStalePermissions([lost, appID, url("gone/tool").path]) { asked.append($0) }
        try expect(asked == [lost] && idle.cleared.isEmpty && idle.failed.count == 3, "Refuse apps that exist and bare paths; do not claim what is still recorded")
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
        for other in [".codex/auth.json",".codex/state_5.sqlite",".codex/worktrees/project/notes",".claude/settings.json",".claude/projects/example/unrelated.jsonl"] {
            try write(other)
        }
        try write(".claude/cache/entry")
        var ai = l.aiRules().compactMap { $0.item() }
        try expect(ai.filter { $0.kind == .history }.count == 4 && ai.filter { $0.kind == .cache }.count == 1 && ai.count == 5,
                   "Scoped AI rules exclude accounts, projects, and state databases")
        let fresh = ai.first { $0.kind == .history }!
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
        try expect(swapped.moved.isEmpty && swapped.failed.first?.contains("변경") == true, "Reject a path replaced with a link")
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
        try expect(names.contains { $0.hasPrefix("my-test-") } && !names.contains(appID + ".plist"), "Throwaway test settings")
        try expect(names.contains("net.elsewhere.gone") && !names.contains("org.dachshouse.gone"), "A remaining app of the same vendor protects data")
        try expect(names.contains("GoneVendor") && !names.contains("TinyVendor"), "Large vendor caches")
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
        // Trash listing, on fixture folders only
        try write("FakeTrash/small")
        try write("FakeTrash/Big.app/blob", Data(repeating: 1, count: 500_000))
        try write("FakeTrash/.DS_Store")
        let bin = TrashBin.scan([url("FakeTrash"), url("NoSuchVolume")])
        try expect(bin.items.map(\.url.lastPathComponent) == ["Big.app", "small"] && bin.summary?.hasPrefix("2개") == true, "Trash lists largest first and ignores unreadable extra volumes")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: url("FakeTrash").path)
        let locked = TrashBin.scan([url("FakeTrash")])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url("FakeTrash").path)
        if case .denied = locked {} else { throw TestFailure(message: "Missing permission is reported as such, not as an empty trash") }
        try expect(locked.summary == nil, "No size is claimed for an unreadable trash")
        try expect(TrashBin.failure(code: 0, output: "") == nil && TrashBin.failure(code: 1, output: "error (-1743)")?.contains("자동화") == true, "Finder consent message")
        // Build outputs
        var dev = l
        dev.projectRoots = [url("Work")]
        for f in ["web/package.json", "web/node_modules/a/index.js", "web/dist/out.js", "orphan/node_modules/a.js", "rust/Cargo.toml", "rust/target/debug/.fingerprint/a", "rust/target/debug/deps/a",
                  "rust/target/keep/notes", "ios/.build/run/ModuleCache.noindex/a", "ios/.build/run/Build/a", "ios/.build/testflight/App.xcarchive/a", "java/build/a",
                  "kept/package.json", "kept/node_modules/a.js"] { try write("Work/" + f) }
        for args in [["init", "-q"], ["add", "-f", "node_modules"]] {
            _ = try runCommand(URL(fileURLWithPath: "/usr/bin/git"), ["-C", url("Work/kept").path] + args)
        }
        let outputs = dev.devRules().filter { $0.url.path.hasPrefix(url("Work").path) }
        try expect(Set(outputs.map(\.title)) == ["web/node_modules", "rust/target/debug", "ios/.build/run"], "Build outputs need evidence; archives, dist and committed folders stay")
        let built = outputs.first { $0.title == "ios/.build/run" }!.item()!
        let busy = dev.moveToTrash([built]) { _ in throw TestFailure(message: "Should not execute") }
        try expect(busy.moved.isEmpty && busy.failed.first?.contains("24시간") == true, "A build folder changed today stays")
        try expect((try? JSONDecoder().decode(Usage.self, from: Data(#"{"bytes":5,"partial":false}"#.utf8)))?.bytes == 5, "Measurements saved by 0.1.0 still load")
        var watch = Watched(path: base.path)
        try write("Watch/one")
        watch.record(try FolderSnapshot.scan(url("Watch")))
        try write("Watch/two", Data(repeating: 0x71, count: 32768))
        watch.record(try FolderSnapshot.scan(url("Watch")))
        try expect(watch.last!.bytes > watch.before!.bytes && watch.last!.rows.count == 2, "Folder growth and previous measurement")
        let loaded = try JSONDecoder().decode(Watched.self, from: JSONEncoder().encode(watch))
        try expect(loaded.before?.bytes == watch.before?.bytes && loaded.last?.bytes == watch.last?.bytes, "Snapshot round trip")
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
        let unrelated = url("Other.app")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in ["org.example.package"] }, signing: { _ in nil }).channel == .brew, "Cask via pkg receipt")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in ["third.party.pkg"] }, signing: { _ in nil }).manual, "PKG routes to vendor")
        try write("Other.app/Contents/_MASReceipt/receipt")
        try expect(identifySource(unrelated, catalog: catalog, pkg: { _ in [] }, signing: { _ in nil }).channel == .store, "App Store receipt")
        let other = url("Direct.app")
        try expect(identifySource(other, catalog: catalog, pkg: { _ in [] }, signing: { _ in "Developer ID Application: Vendor" }).channel == .external, "Developer ID distribution")
        try expect(identifySource(other, catalog: catalog, pkg: { _ in [] }, signing: { _ in nil }).channel == .unknown, "Unattributed app")
        try expect(identifySource(URL(fileURLWithPath: "/System/Applications/Mail.app"), catalog: catalog).channel == .system, "System app")
        let oldStamp = Stamp(app.id)!
        let plan = CaskReview(app: managedApp, stamp: oldStamp, affectedApps: [app.name], extras: [])
        let skipDirect = managed.moveToTrash(found.filter { $0.kind == .app }) { _ in throw HouseError("unexpected") }
        try expect(skipDirect.failed.count == 1 && skipDirect.moved.isEmpty, "An app newly managed by Homebrew cannot follow a stale direct-removal plan")
        do {
            _ = try await managed.removeCask(plan, permissions: recorder) { _ in throw HouseError("중단") }
            throw TestFailure(message: "A failed cask removal was reported as done")
        } catch let error as HouseError {
            try expect(resets == [appID, appID] && error.message.contains("중단") && error.message.contains("초기화했어요"), "A failed cask removal says permissions were reset")
        }
        resets = []
        _ = try await managed.removeCask(plan) { cask in
            let ordinary = Cask(token: cask.token, prefix: cask.prefix, attention: false, actions: [])
            try await CaskRunner.execute(ordinary)
            let script = url("shell-test/remove.command")
            try write("shell-test/remove.command", Data(CaskRunner.terminalScript(cask).utf8))
            let run = try runCommand(URL(fileURLWithPath: "/bin/bash"), [script.path])
            let status = try String(contentsOf: url("shell-test/status"), encoding: .utf8)
            try expect(run.code == 0 && status.trimmingCharacters(in: .whitespacesAndNewlines) == "0", "Terminal route and result propagation")
            try fm.moveItem(at: app.url, to: url("Removed-sample.app"))

        }
        try fm.removeItem(at: url(staged + "/Sample.app"))
        do {
            _ = try managed.confirmedCask(for: managedApp, stamp: oldStamp)
            throw TestFailure(message: "A removed cask registration was accepted")
        } catch is HouseError {}
        try await MainActor.run {
            let domain = "DachsHouse.ThemeChecks" // Fixed name: cfprefsd rewrites the file after removal, so a UUID would pile up.
            let defaults = UserDefaults(suiteName: domain)!
            defaults.removePersistentDomain(forName: domain)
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
        }
        // Moving a downloaded copy into Applications
        func house(_ path: String, build: Int) throws {
            let info: [String: String] = ["CFBundleIdentifier": appID, "CFBundleVersion": String(build), "CFBundlePackageType": "APPL"]
            try write(path + "/Contents/Info.plist", try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
        }
        try house("Downloads/DachsHouse.app", build: 5)
        try house("Installed/DachsHouse.app", build: 4)
        _ = try runCommand(URL(fileURLWithPath: "/usr/bin/xattr"), ["-w", "com.apple.quarantine", "0081;00000000;Safari;", url("Downloads/DachsHouse.app/Contents/Info.plist").path])
        let downloaded = Relocation(running: url("Downloads/DachsHouse.app"), home: base, applications: url("Installed"))
        try expect(downloaded.needed && !downloaded.leavesOriginal && !downloaded.installedIsCurrent, "A newer unpacked copy offers to replace the installed one")
        try expect(!Relocation(running: url("Applications/DachsHouse.app"), home: base, applications: url("Installed")).needed, "An installed copy stays put")
        var binned = [String]()
        try downloaded.perform { binned.append($0.path); try fm.moveItem(at: $0, to: url("Binned-" + UUID().uuidString)) }
        try expect(binned == [url("Installed/DachsHouse.app").path, url("Downloads/DachsHouse.app").path], "The old copy and the unpacked one go to the Trash")
        try expect(Relocation.buildNumber(url("Installed/DachsHouse.app")) == 5, "The new copy is in place")
        let mark = try runCommand(URL(fileURLWithPath: "/usr/bin/xattr"), ["-p", "com.apple.quarantine", url("Installed/DachsHouse.app/Contents/Info.plist").path])
        try expect(mark.code != 0, "The installed copy drops the download mark")
        try house("Downloads/DachsHouse.app", build: 3)
        try expect(Relocation(running: url("Downloads/DachsHouse.app"), home: base, applications: url("Installed")).installedIsCurrent, "An older download opens the installed copy instead")
        print("PASS — inventory, exact matching, app failure ordering, AI isolation, active history, link replacement, orphan checks, native Trash, folder deltas, persistence, disk capacity, install sources, Homebrew removal, theme switching and persistence, permission cleanup, moving into Applications.")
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
            print("Read-only audit: \(found.count) apps, AppCleaner found: \(found.contains { $0.bundle == "net.freemacsoft.AppCleaner" }), \(ai.count) AI entries, \(ai.filter { $0.kind == .history }.count) history entries.")
        }
    }
}
