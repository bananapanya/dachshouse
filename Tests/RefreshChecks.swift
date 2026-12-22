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
    try expect(model.checked.isEmpty, "Another app starts with nothing selected")
    try await settle("Its files load") { !model.loading && model.candidates.count == 4 }
    let kept = url("Library/Preferences/\(bundle).plist").path, removed = url("Library/Caches/\(bundle)").path
    model.checked = [kept, removed]
    try expect(model.checked.isSubset(of: model.candidates.map(\.id)), "Fixture rows")
    try fm.removeItem(atPath: removed)
    model.discover()
    try await settle("The refresh ends") { !model.inventoryBusy && !model.loading && model.candidates.count == 3 }
    try expect(model.checked == [kept], "A refresh keeps the selection of rows that are still there, and only those")
    try fm.removeItem(at: first.url)
    model.discover()
    try await settle("The removed app leaves the list") { !model.inventoryBusy && !model.loading && model.apps.count == 1 && !model.candidates.isEmpty }
    try expect(model.appID != first.id && model.checked.isEmpty, "The app shown instead starts with nothing selected")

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
