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
        let a = UUID().uuidString.lowercased()
        try write(".claude/projects/example/" + a + ".jsonl")
        try write(".claude/projects/example/" + a + "/subagents/agent-demo.jsonl")
        try write(".codex/sessions/2026/12/04/rollout-2026-12-04T01-02-03-" + a + ".jsonl")
        for other in [".codex/auth.json",".codex/state_5.sqlite",".codex/worktrees/project/notes",".claude/settings.json",".claude/projects/example/unrelated.jsonl"] {
            try write(other)
        }
        try write(".claude/cache/entry")
        var ai = l.aiRules().compactMap { $0.item() }
        try expect(ai.filter { $0.kind == .history }.count == 3 && ai.filter { $0.kind == .cache }.count == 1 && ai.count == 4,
                   "Scoped AI rules exclude accounts, projects, and state databases")
        let session = ai.first { $0.kind == .history }!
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
            let domain = "DachsHouse.ThemeChecks." + UUID().uuidString
            let defaults = UserDefaults(suiteName: domain)!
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
        print("PASS — inventory, exact matching, app failure ordering, AI isolation, active history, link replacement, orphan checks, native Trash, folder deltas, persistence, disk capacity, install sources, Homebrew removal, theme switching and persistence.")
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
