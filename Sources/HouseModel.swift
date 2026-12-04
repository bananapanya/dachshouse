import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "저장 공간", apps = "설치 앱", agents = "AI 저장 공간", remains = "잔여 파일"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: return "chart.bar.xaxis"
        case .apps: return "square.grid.2x2"
        case .agents: return "bubble.left.and.text.bubble.right"
        case .remains: return "tray.2"
        }
    }
}
struct Review: Identifiable { let id = UUID(); let items: [Candidate] }
struct Notice: Identifiable { let id = UUID(); let title: String; let detail: String }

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
    @Published var appID: String?
    @Published var candidates = [Candidate]()
    @Published var checked = Set<String>()
    @Published var loading = false
    @Published var inventoryBusy = false
    @Published var moving = false
    @Published var caskReview: CaskReview?
    @Published var review: Review?
    @Published var notice: Notice?
    private var request = UUID()
    private var inventoryJob: Task<Void, Never>?
    private var historyReadable = true
    private var clock: Timer?
    private var initialized = false
    var layout: Layout {
        let extra = UserDefaults.standard.stringArray(forKey: "appFolders") ?? []
        var l = Layout()
        l.appRoots += extra.map { URL(fileURLWithPath: $0) }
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
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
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
        for f in history.folders where Date().timeIntervalSince(f.last?.date ?? .distantPast) >= 900 {
            if folderErrors[f.path] == nil { measure(f.url) }
        }
    }
    func refreshRunning() {
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
    func pickFolder(appRoot: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = appRoot ? "검색 폴더 추가" : "모니터링 시작"
        guard panel.runModal() == .OK, let url = panel.url?.resolvingSymlinksInPath().standardizedFileURL else { return }
        if appRoot {
            var paths = UserDefaults.standard.stringArray(forKey: "appFolders") ?? []
            if !layout.appRoots.contains(where: { $0.path == url.path }) { paths.append(url.path) }
            UserDefaults.standard.set(paths, forKey: "appFolders")
            discover()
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
        reloadCandidates()
        if p == .apps && apps.isEmpty { discover() }
    }
    func discover() {
        inventoryJob?.cancel()
        let locations = layout
        inventoryBusy = true
        refreshRunning()
        inventoryJob = Task {
            let found = await Task.detached(priority: .utility) { locations.inventory() }.value
            guard !Task.isCancelled else { return }
            apps = found
            if !found.contains(where: { $0.id == appID }) {
                appID = found.first(where: { !$0.protected })?.id ?? found.first?.id
            }
            inventoryBusy = false
            if page == .apps { reloadCandidates() }
            for group in stride(from: 0, to: found.count, by: 6) {
                guard !Task.isCancelled else { return }
                let batch = Array(found[group..<min(group + 6, found.count)])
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
        let token = UUID()
        request = token
        checked.removeAll()
        candidates = []
        let target = page, app = currentApp, known = apps, locations = layout
        if target == .overview || (target == .apps && app == nil) { loading = false; return }
        loading = true
        Task {
            let rows: [Candidate] = await Task.detached(priority: .userInitiated) {
                let rules: [Rule]
                switch target {
                case .apps: rules = app.map { locations.appRules($0, apps: known) } ?? []
                case .agents: rules = locations.aiRules()
                case .remains: rules = locations.leftovers(apps: locations.inventory())
                case .overview: rules = []
                }
                return rules.compactMap { $0.item() }.sorted {
                    if $0.kind == .app { return true }
                    if $1.kind == .app { return false }
                    return $0.size.bytes > $1.size.bytes
                }
            }.value
            guard token == request else { return }
            loading = false
            candidates = rows
        }
    }
    func eligible(_ item: Candidate) -> Bool { !moving && !(item.ownerID.map(running.contains) ?? false) }
    func toggle(_ c: Candidate) {
        guard eligible(c) else { return }
        if !checked.insert(c.id).inserted { checked.remove(c.id) }
    }
    func toggleSet(_ items: [Candidate]) {
        let ids = Set(items.filter(eligible).map(\.id))
        if ids.isSubset(of: checked) { checked.subtract(ids) } else { checked.formUnion(ids) }
    }
    func reviewCask(_ app: MacApp) {
        guard !moving, let cask = app.source.cask, let stamp = Stamp(app.id) else { return }
        let affected = apps.filter { $0.source.cask == cask }.map(\.name)
        let extras = selected.filter { $0.origin == .app(app.id) && $0.kind != .app }
        caskReview = CaskReview(app: app, stamp: stamp, affectedApps: affected, extras: extras)
    }
    func uninstall(_ plan: CaskReview) {
        guard !moving else { return }
        caskReview = nil
        moving = true
        let locations = layout
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try await locations.removeCask(plan) }.value
                let details = "Cask 제거 완료. 추가로 휴지통에 옮긴 파일 " + String(result.moved.count) + "개."
                notice = Notice(title: plan.app.name + " 제거 완료", detail: ([details] + result.failed).joined(separator: "\n"))
            } catch { notice = Notice(title: "Homebrew 제거 결과 확인", detail: error.localizedDescription) }
            moving = false
            discover()
            tick()
        }
    }
    func submit(_ items: [Candidate]) {
        guard !moving, !items.isEmpty else { return }
        review = nil
        moving = true
        let locations = layout
        Task {
            let report = await Task.detached(priority: .userInitiated) { locations.moveToTrash(items) }.value
            moving = false
            notice = Notice(title: "휴지통으로 \(report.moved.count)개 이동",
                            detail: report.failed.isEmpty ? "휴지통을 비우기 전에는 Finder에서 복구할 수 있어요."
                                : "이동하지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n"))
            if page == .apps { discover() } else { reloadCandidates() }
            tick()
        }
    }
}
