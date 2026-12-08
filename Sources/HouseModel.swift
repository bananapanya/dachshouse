import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "저장 공간", apps = "설치 앱", dev = "빌드 캐시", agents = "AI 저장 공간", remains = "잔여 파일", trash = "휴지통"
    var id: Self { self }
    var scans: Bool { self == .dev || self == .agents || self == .remains }
    var symbol: String {
        switch self {
        case .overview: return "chart.bar.xaxis"
        case .apps: return "square.grid.2x2"
        case .dev: return "hammer"
        case .agents: return "bubble.left.and.text.bubble.right"
        case .remains: return "tray.2"
        case .trash: return "trash"
        }
    }
}
enum RemainsTab: String, CaseIterable { case files = "파일", permissions = "권한" }
struct Review: Identifiable { let id = UUID(); let items: [Candidate] }
struct Notice: Identifiable { let id = UUID(); let title: String; let detail: String; var trashed = false }

@MainActor final class HouseModel: ObservableObject {
    private let preferences: UserDefaults
    @Published var appearance: AppearanceChoice {
        didSet {
            preferences.set(appearance.rawValue, forKey: "houseAppearance")
            NSApp.appearance = appearance.native
        }
    }
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        appearance = preferences.string(forKey: "houseAppearance").flatMap(AppearanceChoice.init(rawValue:)) ?? .system
    }
    @Published var page: Page = .overview
    @Published var history = DiskHistory()
    @Published var disk: VolumePoint?
    @Published var scanningFolders = Set<String>()
    @Published var folderErrors = [String: String]()
    @Published var openFolder: URL?
    @Published var apps = [MacApp]()
    @Published var appSizes = [String: Usage]()
    @Published var running = Set<String>()
    @Published var runningPaths = Set<String>()
    @Published var appID: String?
    @Published var candidates = [Candidate]()
    @Published var outsideOwners = [URL]()
    @Published var checked = Set<String>()
    @Published var checkedApps = Set<String>()
    @Published var loading = false
    @Published var inventoryBusy = false
    @Published var moving = false
    @Published var trash = TrashState.unknown
    @Published var trashBusy = false
    @Published var emptying = false
    @Published var confirmEmpty = false
    @Published var remainsTab = RemainsTab.files
    @Published var permissions = PermissionState.unknown
    @Published var permissionsBusy = false
    @Published var checkedPermissions = Set<String>()
    @Published var confirmPermissions = false
    @Published var caskReview: CaskReview?
    @Published var review: Review?
    @Published var notice: Notice?
    @Published var scannedAt = [Page: Date]()
    private var cache = [Page: [Candidate]]()
    private var scanning = Set<Page>()
    private var request = UUID()
    private var inventoryJob: Task<Void, Never>?
    private var historyReadable = true
    private var clock: Timer?
    private var initialized = false
    var layout: Layout {
        let extra = UserDefaults.standard.stringArray(forKey: "appFolders") ?? []
        var l = Layout()
        l.appRoots += extra.map { URL(fileURLWithPath: $0) }
        l.projectRoots += (UserDefaults.standard.stringArray(forKey: "projectFolders") ?? []).map { URL(fileURLWithPath: $0) }
        return l
    }
    var currentApp: MacApp? { apps.first { $0.id == appID } }
    var selected: [Candidate] { candidates.filter { checked.contains($0.id) } }
    func start() {
        guard !initialized else { return }
        initialized = true
        NSApp.appearance = appearance.native
        do {
            let first = !fm.fileExists(atPath: DiskHistory.storage.path)
            history = try DiskHistory.read()
            if first {
                let paths = [URL(fileURLWithPath: "/Applications"), layout.claude.appendingPathComponent("projects"), layout.codex.appendingPathComponent("sessions")]
                history.folders = paths.filter { fm.fileExists(atPath: $0.path) }.map { Watched(path: $0.path) }
            }
        }
        catch {
            historyReadable = false
            notice = Notice(title: "이전 측정 기록을 열 수 없어요", detail: error.localizedDescription)
        }
        tick()
        // Reading free space is nearly free. Anything that walks files waits for the user.
        clock = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        clock?.tolerance = 600
        refreshRunning()
    }
    func save() {
        guard historyReadable else { return }
        do { try history.save() }
        catch { notice = Notice(title: "측정 기록 저장 실패", detail: error.localizedDescription) }
    }
    func tick() {
        if let point = VolumePoint.read() {
            disk = point
            if history.points.last.map({ point.date.timeIntervalSince($0.date) >= 55 }) ?? true {
                history.sample(point)
                save()
            }
        }
    }
    func refreshOverview() {
        tick()
        history.folders.forEach { measure($0.url) }
    }
    func refreshRunning() {
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        runningPaths = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
    }
    func isRunning(_ app: MacApp) -> Bool { app.placement.stray ? runningPaths.contains(app.id) : running.contains(app.bundle) }
    func copies(of app: MacApp) -> [MacApp] { apps.filter { $0.bundle == app.bundle && $0.id != app.id } }
    func pickFolder(appRoot: Bool = false, projectRoot: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = appRoot || projectRoot ? "검색 폴더 추가" : "모니터링 시작"
        guard panel.runModal() == .OK, let url = panel.url?.resolvingSymlinksInPath().standardizedFileURL else { return }
        if appRoot {
            var paths = UserDefaults.standard.stringArray(forKey: "appFolders") ?? []
            if !layout.appRoots.contains(where: { $0.path == url.path }) { paths.append(url.path) }
            UserDefaults.standard.set(paths, forKey: "appFolders")
            discover()
        } else if projectRoot {
            var paths = UserDefaults.standard.stringArray(forKey: "projectFolders") ?? []
            if !layout.projectRoots.contains(where: { $0.path == url.path }) { paths.append(url.path) }
            UserDefaults.standard.set(paths, forKey: "projectFolders")
            reloadCandidates()
        } else {
            if !history.folders.contains(where: { $0.path == url.path }) { history.folders.append(Watched(path: url.path)) }
            save()
            measure(url)
        }
    }
    func stopWatching(_ path: String) {
        history.folders.removeAll { $0.path == path }
        folderErrors[path] = nil
        save()
    }
    func measure(_ url: URL) {
        guard scanningFolders.insert(url.path).inserted else { return }
        Task {
            let result = await Task.detached(priority: .utility) { Result { try FolderSnapshot.scan(url) } }.value
            scanningFolders.remove(url.path)
            guard let i = history.folders.firstIndex(where: { $0.path == url.path }) else { return }
            switch result {
            case .success(let value):
                history.folders[i].record(value)
                folderErrors[url.path] = nil
                save()
            case .failure(let e): folderErrors[url.path] = e.localizedDescription
            }
        }
    }
    func switchPage(_ p: Page) {
        page = p
        checked.removeAll()
        if p.scans {
            request = UUID() // Drop a pending app lookup.
            candidates = cache[p] ?? []
            loading = scanning.contains(p)
            // Results stay until the user asks again. The build scan reads whole projects, so it never starts by itself.
            if cache[p] == nil && p != .dev { scan(p) }
            return
        }
        reloadCandidates()
        if p == .apps && apps.isEmpty { discover() }
        if p == .trash, trash.summary == nil { refreshTrash() }
    }
    private func scan(_ p: Page) {
        if page == p { checked.removeAll(); candidates = []; loading = true }
        guard scanning.insert(p).inserted else { return }
        let locations = layout
        Task {
            let rows = await Task.detached(priority: .userInitiated) { () -> [Candidate] in
                let rules: [Rule]
                switch p {
                case .dev: rules = locations.devRules()
                case .agents: rules = locations.aiRules()
                default: rules = locations.leftovers(apps: locations.inventory())
                }
                return parallelMap(rules, { $0.item() }).compactMap { $0 }.filter { p != .dev || $0.size.bytes >= 10_000_000 }
                    .sorted { $0.size.bytes > $1.size.bytes }
            }.value
            scanning.remove(p)
            cache[p] = rows
            scannedAt[p] = Date()
            if page == p { candidates = rows; loading = false }
        }
    }
    /// Files just moved leave the lists without another scan.
    func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let gone = Set(ids)
        for (p, rows) in cache { cache[p] = rows.filter { !gone.contains($0.id) } }
        candidates.removeAll { gone.contains($0.id) }
        checked.subtract(gone)
        staleTrash()
    }
    private func staleTrash() {
        trash = TrashState.unknown
        if page == .trash { refreshTrash() }
    }
    func refreshTrash() {
        guard !trashBusy else { return }
        trashBusy = true
        Task {
            trash = await Task.detached(priority: .userInitiated) { TrashBin.scan() }.value
            trashBusy = false
        }
    }
    func emptyTrash() {
        guard !moving else { return }
        confirmEmpty = false
        moving = true // Nothing may be moved into the trash while it is being emptied.
        emptying = true
        let before = VolumePoint.read()
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try TrashBin.empty() } }.value
            moving = false
            emptying = false
            tick()
            refreshTrash()
            switch result {
            case .success:
                let after = VolumePoint.read()
                let space = before.flatMap { b in after.map { "여유 공간 " + diskText(b.free) + " → " + diskText($0.free) + "\n" } } ?? ""
                notice = Notice(title: "휴지통을 비웠어요", detail: space + "macOS가 공간을 정리하는 데 몇 분 걸릴 수 있어요.")
            case .failure(let error): notice = Notice(title: "휴지통 비우기 확인", detail: error.localizedDescription)
            }
        }
    }
    func refreshPermissions() {
        guard !permissionsBusy, !moving else { return }
        permissionsBusy = true
        checkedPermissions.removeAll()
        permissions = .unknown
        let locations = layout
        Task {
            permissions = await Task.detached(priority: .userInitiated) { locations.stalePermissions(apps: locations.inventory()) }.value
            permissionsBusy = false
        }
    }
    func togglePermissions() {
        let ids = Set(permissions.items.filter(\.bulk).map(\.id))
        if ids.isSubset(of: checkedPermissions) { checkedPermissions.removeAll() } else { checkedPermissions.formUnion(ids) }
    }
    func clearPermissions(_ clients: [String]) {
        guard !moving, !permissionsBusy, !clients.isEmpty else { return }
        confirmPermissions = false
        moving = true
        permissionsBusy = true
        let locations = layout
        Task {
            let report = await Task.detached(priority: .userInitiated) { locations.clearStalePermissions(clients) }.value
            moving = false
            permissionsBusy = false
            checkedPermissions.removeAll()
            permissions = report.state
            notice = Notice(title: "앱 \(report.cleared.count)개의 권한을 지웠어요",
                            detail: report.failed.isEmpty ? "권한 기록에서 사라진 것까지 확인했어요." : "지우지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n"))
        }
    }
    func discover(remeasure: Bool = true) {
        inventoryJob?.cancel()
        let locations = layout
        inventoryBusy = true
        refreshRunning()
        inventoryJob = Task {
            let found = await Task.detached(priority: .utility) { locations.inventory() }.value
            guard !Task.isCancelled else { return }
            apps = found
            checkedApps.formIntersection(found.map(\.id))
            if !found.contains(where: { $0.id == appID }) {
                appID = found.first(where: { !$0.protected })?.id ?? found.first?.id
            }
            inventoryBusy = false
            if page == .apps { reloadCandidates() }
            let unsized = remeasure ? found : found.filter { appSizes[$0.id] == nil }
            for group in stride(from: 0, to: unsized.count, by: 6) {
                guard !Task.isCancelled else { return }
                let batch = Array(unsized[group..<min(group + 6, unsized.count)])
                let sizes = await Task.detached(priority: .utility) {
                    Dictionary(uniqueKeysWithValues: batch.map { ($0.id, Usage($0.url)) })
                }.value
                guard !Task.isCancelled else { return }
                appSizes.merge(sizes) { _, updated in updated }
            }
        }
    }
    func selectApp(_ id: String) { appID = id; reloadCandidates() }
    func reloadCandidates() {
        if page.scans { scan(page); return }
        let token = UUID()
        request = token
        checked.removeAll()
        candidates = []
        outsideOwners = []
        let target = page, app = currentApp, known = apps, locations = layout
        if target == .overview || target == .trash || (target == .apps && app == nil) { loading = false; return }
        loading = true
        Task {
            let (rows, owners): ([Candidate], [URL]) = await Task.detached(priority: .userInitiated) {
                let rules = app.map { locations.appRules($0, apps: known) } ?? []
                let rows = parallelMap(rules, { $0.item() }).compactMap { $0 }.sorted {
                    if ($0.kind == .app) != ($1.kind == .app) { return $0.kind == .app }
                    return $0.size.bytes > $1.size.bytes
                }
                return (rows, app.map { locations.outsideOwners(of: $0, apps: known) } ?? [])
            }.value
            guard token == request else { return }
            loading = false
            candidates = rows
            outsideOwners = owners
        }
    }
    func lockReason(_ item: Candidate) -> String? {
        if item.ownerID.map(running.contains) ?? false { return "앱 실행 중" }
        if runningPaths.contains(where: { $0 == item.id || $0.hasPrefix(item.id + "/") }) { return "이 위치의 앱 실행 중" }
        return item.recentUse
    }
    func eligible(_ item: Candidate) -> Bool { !moving && lockReason(item) == nil }
    func toggle(_ c: Candidate) {
        guard eligible(c) else { return }
        if !checked.insert(c.id).inserted { checked.remove(c.id) }
    }
    func toggleSet(_ items: [Candidate]) {
        let ids = Set(items.filter(eligible).map(\.id))
        if ids.isSubset(of: checked) { checked.subtract(ids) } else { checked.formUnion(ids) }
    }
    func appLock(_ app: MacApp) -> String? {
        if !app.bodyMovable { return app.protected ? "보호된 앱" : "앱을 열어 하나씩 제거하세요" }
        return isRunning(app) ? "실행 중" : nil
    }
    func toggleApps(_ list: [MacApp]) {
        let ids = Set(list.filter { appLock($0) == nil }.map(\.id))
        if ids.isSubset(of: checkedApps) { checkedApps.subtract(ids) } else { checkedApps.formUnion(ids) }
    }
    func reviewApps() {
        let chosen = apps.filter { checkedApps.contains($0.id) && appLock($0) == nil }
        guard !moving, !chosen.isEmpty else { return }
        let known = apps, locations = layout
        Task {
            let items = await Task.detached(priority: .userInitiated) { locations.bodies(of: chosen, apps: known) }.value
            if items.isEmpty { notice = Notice(title: "옮길 앱이 없어요", detail: "선택한 앱이 이미 옮겨졌거나 바뀌었어요. 목록을 새로 고치세요.") }
            else { review = Review(items: items) }
        }
    }
    func reviewCask(_ app: MacApp) {
        guard !moving, let cask = app.source.cask, let stamp = Stamp(app.id) else { return }
        let affected = apps.filter { $0.source.cask == cask }.map(\.name)
        let extras = selected.filter { $0.origin == .app(app.id) && $0.kind != .app }
        caskReview = CaskReview(app: app, stamp: stamp, affectedApps: affected, extras: extras)
    }
    /// The app being removed, when nothing else would lose its permissions.
    func resettable(_ app: MacApp?) -> MacApp? {
        guard let app, PermissionReset.arguments(app.bundle) != nil, copies(of: app).isEmpty else { return nil }
        return app
    }
    func uninstall(_ plan: CaskReview, clearPermissions: Bool = false) {
        guard !moving else { return }
        caskReview = nil
        moving = true
        let locations = layout
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try await locations.removeCask(plan, permissions: clearPermissions ? .live : nil) }.value
                let details = "Cask 제거 완료. 추가로 휴지통에 옮긴 파일 " + String(result.moved.count) + "개."
                notice = Notice(title: plan.app.name + " 제거 완료", detail: ([details] + result.notes + result.failed).joined(separator: "\n"), trashed: !result.moved.isEmpty)
            } catch { notice = Notice(title: "Homebrew 제거 결과 확인", detail: error.localizedDescription) }
            moving = false
            cache[.remains] = nil
            permissions = .unknown
            staleTrash()
            discover(remeasure: false)
            tick()
        }
    }
    func submit(_ items: [Candidate], clearPermissions: Bool = false) {
        guard !moving, !items.isEmpty else { return }
        review = nil
        moving = true
        let locations = layout
        Task {
            let report = await Task.detached(priority: .userInitiated) { locations.moveToTrash(items, permissions: clearPermissions ? .live : nil) }.value
            moving = false
            notice = Notice(title: "휴지통으로 \(report.moved.count)개 이동",
                            detail: report.notes.map { $0 + "\n" }.joined() + (report.failed.isEmpty ? "휴지통을 비워야 저장 공간이 늘어납니다. 비우기 전에는 되돌릴 수 있어요."
                                : "이동하지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n")),
                            trashed: !report.moved.isEmpty)
            forget(report.moved)
            if items.contains(where: { $0.kind == .app }) { cache[.remains] = nil; permissions = .unknown }
            if page == .apps { discover(remeasure: false) }
            tick()
        }
    }
}
