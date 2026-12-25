import SwiftUI

/// Lists that are read in the background while the user keeps working.
@MainActor func checkRefresh(in folder: URL) async throws {
    let id = "DachsHouse.RefreshChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    func url(_ path: String) -> URL { folder.appendingPathComponent(path) }
    func write(_ path: String, _ content: Data = Data(repeating: 1, count: 8192)) throws {
        try fm.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url(path))
    }
    func settle(_ message: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try expect(done(), message)
    }
    func house() -> HouseModel {
        let model = HouseModel(preferences: prefs)
        model.baseLayout = { Layout(home: folder, roots: [folder.appendingPathComponent("Apps")], temp: folder.appendingPathComponent("Temp")) }
        return model
    }

    // The Trash changes while it is being read
    try write("Old.txt")
    let old = TrashItem(url: url("Old.txt"), usage: Usage(url("Old.txt")), added: nil)
    for stays in [true, false] {
        let model = house(), scans = TrashScans(first: .ready([old]), later: .ready([]))
        model.scanTrash = { _ in scans.read() }
        model.page = .trash
        model.refreshTrash()
        try await settle("The first read starts") { scans.count == 1 }
        if !stays { model.page = .mac }
        model.forget([url("Moved.txt").path])
        scans.release()
        try await settle("Reading ends") { !model.trashBusy }
        if stays {
            try expect(scans.count == 2 && model.trash.summary != nil && model.trash.items.isEmpty, "Read the Trash again after a move, instead of listing what was there before")
        } else {
            try expect(scans.count == 1 && model.trash.summary == nil, "Away from the page an outdated list is dropped and nothing is read")
            model.switchPage(.trash)
            try await settle("Opening the page reads it") { model.trash.summary != nil && !model.trashBusy }
            try expect(model.trash.items.isEmpty, "Opening the page shows the Trash as it is now")
        }
    }

    // Other apps use the Trash too, so it is read on every visit and once more before it is emptied.
    // Nothing here calls emptyTrash(): it asks Finder to erase the real one.
    let visitor = house(), reads = TrashScans(first: .ready([old]), later: .ready([]))
    visitor.scanTrash = { _ in reads.read() }
    visitor.trash = .ready([old])
    visitor.switchPage(.trash)
    try await settle("Coming back to the page reads it") { reads.count == 1 }
    try expect(visitor.trash.items.count == 1 && !visitor.canEmptyTrash, "The earlier list stays while it is read again, but cannot be emptied yet")
    reads.release()
    try await settle("Reading ends") { !visitor.trashBusy }
    try expect(visitor.canEmptyTrash, "A Trash with files in it can be emptied")
    visitor.askToEmptyTrash()
    try expect(visitor.confirmEmpty && !visitor.canEmptyTrash, "Erasing waits until the sheet lists what is there now")
    try await settle("The sheet is up to date") { !visitor.trashBusy }
    try expect(reads.count == 2 && visitor.trash.items.isEmpty && !visitor.canEmptyTrash, "Emptied somewhere else meanwhile, there is nothing left to confirm")
    visitor.trash = .denied
    try expect(visitor.canEmptyTrash, "A Trash that cannot be listed can still be emptied")
    visitor.moving = true
    try expect(!visitor.canEmptyTrash, "Not while files are moving")

    // A row chosen before its app was opened leaves the selection, because its checkbox is locked now
    if let opened = Layout.runningBundleIDs.first, let stamp = Stamp(url("Old.txt").path) {
        let model = house()
        func row(_ name: String, _ owner: String) -> Candidate {
            Candidate(url: url(name), title: name, owner: "", kind: .data, stamp: stamp, size: old.usage, origin: .leftover, ownerID: owner, group: name)
        }
        model.candidates = [row("Open", opened), row("Closed", "org.dachshouse.not-running")]
        model.checked = Set(model.candidates.map(\.id))
        model.refreshRunning()
        try expect(model.checked == [url("Closed").path], "Rows of an app that is running now are no longer selected")
    }
    // The list marks apps that share a bundle ID, whatever its case
    let listed = house()
    func app(_ name: String, _ bundle: String) -> MacApp {
        MacApp(url: url(name), name: name, bundle: bundle, version: "1", modified: nil, protected: false, source: InstallSource(channel: .unknown, evidence: ""))
    }
    listed.apps = [app("One.app", "org.example.Copy"), app("Two.app", "org.example.copy"), app("Three.app", "org.example.other")]
    try expect(listed.repeatedBundles == ["org.example.copy"] && listed.apps.map { !listed.copies(of: $0).isEmpty } == [true, true, false],
               "Only apps with another copy on the list are marked")
    listed.apps.removeLast(2)
    try expect(listed.repeatedBundles.isEmpty, "Removing the other copy clears the mark")
    // The same apps are running, so asking again changes nothing
    listed.refreshRunning()
    let seen = (listed.running, listed.runningPaths)
    listed.refreshRunning()
    try expect(!seen.1.isEmpty && seen.1.allSatisfy { $0.hasPrefix("/") } && listed.runningPaths.isSuperset(of: seen.1.intersection(
        NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })), "Remembered app locations match the disk")
    // A row is locked by an app running at its path or anywhere inside it, and by nothing else
    if let file = Stamp(url("Old.txt").path), let directory = Stamp(folder.path) {
        let model = house()
        model.runningPaths = ["/a/App.app/Contents/Helpers/Helper.app", "/b/Tool.app"]
        func locked(_ path: String, _ stamp: Stamp) -> Bool {
            model.lockReason(Candidate(url: URL(fileURLWithPath: path), title: path, owner: "", kind: .data, stamp: stamp, size: old.usage, origin: .leftover, group: path)) != nil
        }
        try expect(locked("/a/App.app", directory) && locked("/a", directory) && locked("/b/Tool.app", file) && locked("/a/App.app/Contents/Helpers", directory),
                   "A folder with a running app anywhere inside it is locked, and so is the running app itself")
        try expect(!locked("/a/App", directory) && !locked("/a/App.app/Contents/Helpers/Help", directory) && !locked("/b/Tool", directory) && !locked("/a", file) && !locked("/c", directory),
                   "A neighbour whose name only starts the same, a plain file and an unrelated folder are not")
        model.runningPaths = []
        try expect(!locked("/a/App.app", directory), "Nothing stays locked after the app quits")
    }

    // Folders added to a search can be taken out again
    prefs.set([url("Projects").path], forKey: "projectFolders")
    prefs.set([url("MoreApps").path], forKey: "appFolders")
    let folders = house()
    try expect(folders.layout.projectRoots.map(\.path).contains(url("Projects").path) && folders.layout.appRoots.map(\.path).contains(url("MoreApps").path), "Added folders are searched")
    folders.removeProjectFolder(url("Projects").path)
    folders.removeAppFolder(url("MoreApps").path)
    try expect(!folders.layout.projectRoots.map(\.path).contains(url("Projects").path) && folders.projectFolders.isEmpty && folders.appFolders.isEmpty
               && !folders.loading, "A folder that was taken out is not searched, and taking it out starts no build scan")
    try await settle("The app list ends") { !folders.inventoryBusy }

    // Refreshing the app list keeps what was selected
    func install(_ name: String) throws -> String {
        let bundle = "org.dachshouse.Refresh" + name
        let info = ["CFBundleIdentifier": bundle, "CFBundleName": name, "CFBundlePackageType": "APPL"]
        try write("Apps/\(name).app/Contents/Info.plist", try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
        for path in ["Library/Caches/\(bundle)/entry", "Library/HTTPStorages/\(bundle)/entry", "Library/Preferences/\(bundle).plist"] { try write(path) }
        return bundle
    }
    let bundle = try install("First")
    _ = try install("Second")
    let model = house()
    model.page = .apps
    model.discover()
    try await settle("The app list loads") { model.apps.count == 2 && !model.loading && !model.candidates.isEmpty }
    guard let first = model.apps.first(where: { $0.bundle == bundle }) else { throw TestFailure(message: "Fixture app") }
    model.selectApp(first.id)
    try expect(model.checked.isEmpty, "Nothing of the app shown before stays selected while another one is read")
    try await settle("Its files load") { !model.loading && model.candidates.count == 4 }
    let all = Set(model.candidates.map(\.id))
    try expect(model.checked == all && all.contains(first.id), "An app that can be removed starts with itself and its files selected")
    // Opening the app locks its rows; quitting it brings the choice back, unless rows were picked by hand meanwhile
    func open() { model.running = [first.bundleKey]; model.runningPaths = [first.id] }
    open()
    try expect(model.removalChoice.isEmpty, "Nothing is chosen for an app that is open")
    model.checked = []
    model.refreshRunning() // Reads the apps that really run; the fixture is not one of them.
    try expect(model.checked == all, "Quitting the app shown selects it and its files")
    let kept = url("Library/Preferences/\(bundle).plist").path, removed = url("Library/Caches/\(bundle)").path
    open()
    model.checked = [kept]
    model.refreshRunning()
    try expect(model.checked == [kept], "Rows picked by hand while it was open stay as they were")
    // An app that stays, because its own remover has to take it out, keeps its settings and data unselected
    let packaged = MacApp(url: first.url, name: first.name, bundle: first.bundle, version: first.version, modified: nil, protected: false,
                          source: InstallSource(channel: .package, evidence: ""))
    let listedApps = model.apps, rows = model.candidates
    model.apps = [packaged]
    model.candidates = rows.filter { $0.kind != .app }
    try expect(model.removalChoice.isEmpty, "Files of an app that this app does not remove are picked by hand")
    model.apps = listedApps
    model.candidates = rows
    model.page = .remains
    try expect(model.removalChoice.isEmpty, "Only the app page chooses by itself")
    model.page = .apps
    try expect(model.removalChoice == all, "Fixture restored")
    model.checked = [kept, removed]
    try expect(model.checked.isSubset(of: model.candidates.map(\.id)), "Fixture rows")
    try fm.removeItem(atPath: removed)
    model.discover()
    try await settle("The refresh ends") { !model.inventoryBusy && !model.loading && model.candidates.count == 3 }
    try expect(model.checked == [kept], "A refresh keeps the selection of rows that are still there, and only those")
    try fm.removeItem(at: first.url)
    model.discover()
    try await settle("The removed app leaves the list") { !model.inventoryBusy && !model.loading && model.apps.count == 1 && !model.candidates.isEmpty }
    try expect(model.appID != first.id && model.checked == Set(model.candidates.map(\.id)) && model.checked.contains(model.appID ?? ""),
               "The app shown instead starts with its own files selected, and none of the removed app's")

    // Coming back to the page shows the app's files as they were read, like the results of a scan
    let readRows = model.candidates.map(\.id)
    model.checked = [readRows[0]]
    model.switchPage(.mac)
    try expect(model.candidates.isEmpty && model.checked.isEmpty, "Another page does not show them")
    model.switchPage(.apps)
    try expect(!model.loading && model.candidates.map(\.id) == readRows && model.checked == Set(readRows), "Coming back shows the same rows at once, chosen as on the first visit")
    model.forget([readRows[0]])
    model.switchPage(.mac)
    model.switchPage(.apps)
    try expect(model.candidates.map(\.id) == Array(readRows.dropFirst()), "A row that was moved meanwhile is not shown again")
    model.discover()
    try await settle("A refresh reads them again") { !model.inventoryBusy && !model.loading && Set(model.candidates.map(\.id)) == Set(readRows) }

    // Removing an app changes what counts as left behind, so the list on screen is read again
    try write("Library/Caches/org.dachshouse.RefreshLate/entry")
    let remains = house()
    remains.switchPage(.remains)
    try await settle("Leftovers are listed") { !remains.loading && remains.candidates.contains { $0.title == "org.dachshouse.RefreshLate" } }
    _ = try install("Late")
    remains.staleRemains()
    try expect(remains.loading && remains.scannedAt[.remains] == nil, "The list is read again as soon as an app was removed")
    try await settle("The new list reflects the apps as they are now") {
        !remains.loading && remains.scannedAt[.remains] != nil && !remains.candidates.contains { $0.title == "org.dachshouse.RefreshLate" }
    }
    remains.switchPage(.mac)
    remains.staleRemains()
    try await Task.sleep(for: .milliseconds(100))
    try expect(remains.scannedAt[.remains] == nil && !remains.loading, "Away from the page nothing is read; the next visit does it")

    // A keep setting reorders its own list only: the other one may hold files the user marked to stay
    if let stamp = Stamp(url("Old.txt").path) {
        let tidying = house()
        func file(_ name: String) -> TidyFile { TidyFile(url: url("Docs/" + name), stamp: stamp, size: 10, dataless: false, root: url("Docs")) }
        let versions = [file("plan final.docx"), file("plan v2.docx"), file("plan v1.docx")], copies = [file("a.pdf"), file("a copy.pdf")]
        tidying.tidyGroups = [.versions: [TidyGroup(id: "v", title: "plan", files: versions, keep: [versions[0].id], key: "plan.docx")],
                              .duplicates: [TidyGroup(id: "d", title: "a", files: copies, keep: [copies[0].id], digest: "d")]]
        tidying.tidyTab = .versions
        tidying.setKept(versions[1], in: "v")
        tidying.tidySettings.keep = .newest
        try expect(tidying.tidyGroups[.versions]?[0].keep == [versions[0].id, versions[1].id], "Changing which copy stays leaves a version marked to stay alone")
        tidying.tidyTab = .duplicates
        tidying.setKept(copies[1], in: "d")
        tidying.tidySettings.versionKeep = 2
        try expect(tidying.tidyGroups[.duplicates]?[0].keep == [copies[1].id], "Changing how many versions stay leaves a copy marked to stay alone")
        tidying.tidySettings.keep = .shortest
        try expect(tidying.tidyGroups[.duplicates]?[0].keep.count == 1 && tidying.tidyGroups[.versions]?[0].keep.count == 2, "Its own list is reordered")
        // The undo button steps past a batch that just failed, so the ones before it stay within reach
        let older = TidyBatch(date: Date(timeIntervalSince1970: 1), auto: false, moves: []), newer = TidyBatch(date: Date(timeIntervalSince1970: 2), auto: true, moves: [])
        tidying.tidyLog.batches = [older, newer]
        try expect(tidying.undoBatch?.date == newer.date, "Undo starts with the newest batch")
        tidying.undoStuck = [newer.date]
        try expect(tidying.undoBatch?.date == older.date, "A batch that could not be put back does not block the one before it")
    }

    // The permission list is read again after an app is removed with the page open
    let page = house()
    page.moving = true
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: PermissionsPanel(model: page))
    window.contentView?.layoutSubtreeIfNeeded()
    defer { window.contentView = nil }
    func read() -> Bool { if case .unknown = page.permissions { return false }; return !page.permissionsBusy }
    try await Task.sleep(for: .milliseconds(300))
    try expect(!read(), "Nothing is read while files are moving")
    page.moving = false
    try await settle("The open page reads permissions once the move ends", read)
    page.permissions = .unknown
    try await settle("The open page reads permissions again after an app is removed", read)
}

/// The first read waits until it is released, so a change can happen in the middle of it.
private final class TrashScans: @unchecked Sendable {
    private let lock = NSLock(), gate = DispatchSemaphore(value: 0)
    private let first: TrashState, later: TrashState
    private var started = 0
    init(first: TrashState, later: TrashState) { self.first = first; self.later = later }
    var count: Int { lock.lock(); defer { lock.unlock() }; return started }
    func release() { gate.signal() }
    func read() -> TrashState {
        lock.lock(); started += 1; let turn = started; lock.unlock()
        guard turn == 1 else { return later }
        _ = gate.wait(timeout: .now() + 10)
        return first
    }
}
