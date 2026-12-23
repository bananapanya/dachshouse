import AppKit
import Darwin

// A running row pins one launch. An installed row represents one on-disk copy.
struct AppFocus: Identifiable {
    let id = UUID()
    let name: String
    let bundle: String
    let url: URL
    let instance: MemoryProcess.ID?
    /// Safari in /Applications is a link. A running app reports the place the link leads to.
    /// Resolved once: the sheet compares it with every running app on each sample.
    let path: String
    static func path(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    init(_ group: MemoryGroup) {
        name = group.app.name
        bundle = group.app.bundle
        url = group.app.url
        instance = group.id
        path = Self.path(url)
    }

    init(name: String, bundle: String, url: URL) {
        self.name = name
        self.bundle = bundle
        self.url = url
        instance = nil
        path = Self.path(url)
    }

    init(_ app: MacApp) {
        name = app.name
        bundle = app.bundle
        url = app.url
        instance = nil
        path = Self.path(url)
    }

    func matches(_ group: MemoryGroup) -> Bool {
        group.app.bundle == bundle && (instance == nil || instance == group.id) && Self.path(group.app.url) == path
    }

    func otherPaths(apps: [MacApp], running: [MemoryGroup]) -> Set<String> {
        let key = bundle.lowercased()
        let installed = apps.filter { $0.bundleKey == key }.map { Self.path($0.url) }
        let live = running.filter { $0.app.bundle.lowercased() == key }.map { Self.path($0.app.url) }
        return Set(installed + live).subtracting([path])
    }
}

extension AppFocus {
    struct Launch {
        let bundle, path: String
        let inDock: Bool // Without a Dock icon it has no row in the memory list.
    }
    @MainActor static func launches() -> [Launch] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundle = app.bundleIdentifier, let url = app.bundleURL else { return nil }
            return Launch(bundle: bundle, path: path(url), inDock: app.activationPolicy == .regular)
        }
    }
    /// Why an app that counts as running cannot be quit from its own page.
    func refusal(_ launches: [Launch], protected: Bool) -> String {
        let copies = launches.filter { $0.bundle.lowercased() == bundle.lowercased() }
        guard let here = copies.first(where: { $0.path == path }) else {
            return copies.first.map { "다른 위치에 있는 같은 앱이 실행 중입니다. 그 앱을 종료하세요.\n" + shortPath(URL(fileURLWithPath: $0.path)) } ?? "이미 종료된 앱입니다."
        }
        if !here.inDock { return "Dock에 나타나지 않는 앱은 여기서 종료할 수 없습니다. 메뉴 막대에 있는 그 앱의 메뉴에서 종료하세요." }
        return protected ? "종료 보호 중인 앱입니다. 메모리의 앱 관리에서 보호를 해제하세요." : "앱 상태를 확인하지 못했습니다. 잠시 후 다시 시도하세요."
    }
}

struct AppDiskUsage {
    struct Cache: Identifiable {
        let url: URL
        let size: Usage
        var id: String { url.path }
    }
    let date: Date
    let source: InstallSource
    let body: Usage
    let caches: [Cache]
    let incomplete: Bool
    let shared: Bool

    var cacheText: String {
        guard !caches.isEmpty else { return incomplete ? "확인 불가" : "발견 안 됨" }
        return Usage.text(caches.reduce(0) { $0 + $1.size.bytes }, partial: incomplete)
    }
}

extension Layout {
    // This is a read-only measurement, independent of removal eligibility and inventory scans.
    func measureApp(_ focus: AppFocus, otherPaths: Set<String>, source: InstallSource? = nil) -> AppDiskUsage? {
        let url = URL(fileURLWithPath: focus.path)
        let info = url.appendingPathComponent("Contents/Info.plist")
        guard safeComponent(focus.bundle), url.pathExtension.lowercased() == "app",
              physical(url), let stamp = Stamp(url.path), stamp.directory,
              physical(info), let metadata = Stamp(info.path), metadata.regular,
              let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == focus.bundle else { return nil }
        let channel = source ?? identifySource(url, catalog: CaskCatalog(prefixes: brewPrefixes))
        let body = Usage(url)
        guard !Task.isCancelled else { return nil }
        let shared = !otherPaths.isEmpty || registeredCopies(focus.bundle).contains {
            AppFocus.path($0) != focus.path && fm.fileExists(atPath: $0.path)
        }
        let library = home.appendingPathComponent("Library")
        let bundle = focus.bundle
        var paths = ["Caches/" + bundle, "Caches/" + bundle + ".ShipIt",
                     "Containers/" + bundle + "/Data/Library/Caches"]
        // Only known product profiles. Do not scan arbitrary folders matching the display name.
        if let profile = Self.appProfiles[bundle] {
            paths.append("Caches/" + profile)
            for folder in ["Cache", "Code Cache", "GPUCache", "CachedData"] {
                paths.append("Application Support/" + profile + "/" + folder)
            }
        }
        var caches = [AppDiskUsage.Cache]()
        var incomplete = false
        var seen = Set<String>()
        for path in paths {
            guard !Task.isCancelled else { return nil }
            let location = library.appendingPathComponent(path)
            guard let item = Stamp(location.path) else {
                if errno != ENOENT { incomplete = true }
                continue
            }
            guard (item.directory || item.regular), physical(location) else { incomplete = true; continue }
            guard seen.insert("\(item.device):\(item.inode)").inserted else { continue }
            let usage = Usage(location)
            if usage.partial { incomplete = true }
            caches.append(.init(url: location, size: usage))
        }
        guard Stamp(url.path) == stamp, Stamp(info.path) == metadata else { return nil }
        return AppDiskUsage(date: Date(), source: channel, body: body, caches: caches,
                          incomplete: incomplete, shared: shared)
    }
}
