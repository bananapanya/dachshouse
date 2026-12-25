import AppKit
import Combine
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case mac = "내 Mac", memory = "메모리", overview = "저장 공간", battery = "배터리"
    case care = "Mac 관리"
    case network = "네트워크", diagnosis = "Mac 진단", activity = "활동 기록", background = "백그라운드"
    case apps = "응용 프로그램", dev = "빌드 캐시", agents = "Claude·Codex", remains = "남은 파일과 권한", tidy = "폴더 정리", trash = "휴지통"
    var id: Self { self }
    var scans: Bool { self == .dev || self == .agents || self == .remains }
    var symbol: String {
        switch self {
        case .mac: return "desktopcomputer"
        case .care: return "wrench.and.screwdriver"
        case .diagnosis: return "stethoscope"
        case .memory: return "memorychip"
        case .overview: return "internaldrive"
        case .apps: return "square.grid.2x2"
        case .dev: return "hammer"
        case .agents: return "bubble.left.and.text.bubble.right"
        case .remains: return "tray.2"
        case .tidy: return "folder.badge.gearshape"
        case .trash: return "trash"
        case .battery: return "battery.75percent"
        case .activity: return "clock.arrow.circlepath"
        case .network: return "arrow.up.arrow.down"
        case .background: return "moon.zzz"
        }
    }
}
enum RemainsTab: String, CaseIterable { case files = "파일", permissions = "권한" }
struct Review: Identifiable { let id = UUID(); let items: [Candidate] }
struct Notice: Identifiable { let id = UUID(); let title: String; let detail: String; var trashed = false }

@MainActor final class HouseModel: ObservableObject {
    let care: CareCenter
    let awake: AwakeKeeper
    private let preferences: UserDefaults
    @Published private(set) var events = [HouseEvent]()
    private var sleepStart: (date: Date, level: Int?)?
    private var lastWake: Date?
    private var lastThermal: ProcessInfo.ThermalState?
    private var workspaceObservers = Set<AnyCancellable>()
    @Published var widgetBoard = WidgetBoard() {
        didSet {
            if let data = try? JSONEncoder().encode(widgetBoard) { preferences.set(data, forKey: "widgetBoard") }
        }
    }
    var widget: WidgetOptions {
        get { widgetBoard[widgetBoard.selection] }
        set { widgetBoard[widgetBoard.selection] = newValue }
    }
    let arrangeWidgets = PassthroughSubject<Void, Never>()
    @Published var editingWidget = false
    var statusDiskVisible = false {
        didSet { if statusDiskVisible != oldValue { scheduleDiskMenu() } }
    }
    @Published var menuOptions: MenuOptions {
        didSet { preferences.set(menuOptions.settings, forKey: "menuOptions") }
    }
    @Published var showDiskMenu: Bool {
        didSet {
            guard oldValue != showDiskMenu else { return }
            preferences.set(showDiskMenu, forKey: "diskMenu")
            scheduleDiskMenu()
        }
    }
    @Published var showDashboard: Bool {
        didSet { preferences.set(showDashboard, forKey: "dashboardMenu") }
    }
    var dashboardInserted: Bool {
        get { showDashboard }
        set { if newValue != showDashboard { showDashboard = newValue } }
    }
    var diskMenuInserted: Bool {
        get { showDiskMenu }
        set { if newValue != showDiskMenu { showDiskMenu = newValue } }
    }
    @Published var closePolicy: WindowClosePolicy {
        didSet { preferences.set(closePolicy.rawValue, forKey: "windowClosePolicy") }
    }
    @Published var compactSidebar: Bool {
        didSet { preferences.set(compactSidebar, forKey: "compactSidebar") }
    }
    @Published var appearance: AppearanceChoice {
        didSet {
            preferences.set(appearance.rawValue, forKey: "houseAppearance")
            NSApp.appearance = appearance.native
        }
    }
    @Published var theme: HouseTheme {
        didSet {
            preferences.set(theme.rawValue, forKey: "houseTheme")
            HouseTheme.apply(theme) { [self] turned in
                guard let chosen = appearance.scheme else { return }
                passingScheme = turned ? (chosen == .dark ? .light : .dark) : nil
            }
        }
    }
    /// Set only while a new theme is applied (`HouseTheme.apply`).
    @Published private(set) var passingScheme: ColorScheme?
    /// What the windows ask for with `preferredColorScheme`.
    var scheme: ColorScheme? { passingScheme ?? appearance.scheme }
    init(preferences: UserDefaults = .standard, power: AwakePower = .system) {
        self.preferences = preferences
        care = CareCenter(preferences: preferences)
        awake = AwakeKeeper(preferences: preferences, power: power)
        widgetBoard = WidgetBoard.restore(from: preferences)
        if let data = preferences.data(forKey: "houseEvents"),
           let saved = try? JSONDecoder().decode([HouseEvent].self, from: data) {
            events = saved
        }
        menuOptions = MenuOptions(settings: preferences.dictionary(forKey: "menuOptions") as? [String: String] ?? [:])
        showDiskMenu = preferences.bool(forKey: "diskMenu")
        showDashboard = preferences.bool(forKey: "dashboardMenu")
        closePolicy = preferences.string(forKey: "windowClosePolicy").flatMap(WindowClosePolicy.init(rawValue:)) ?? .followMenu
        compactSidebar = preferences.bool(forKey: "compactSidebar")
        appearance = preferences.string(forKey: "houseAppearance").flatMap(AppearanceChoice.init(rawValue:)) ?? .system
        let chosen = preferences.string(forKey: "houseTheme").flatMap(HouseTheme.init(rawValue:)) ?? .walnut
        theme = chosen
        HouseTheme.apply(chosen)
        if let saved = preferences.data(forKey: "tidySettings").flatMap({ try? JSONDecoder().decode(TidySettings.self, from: $0) }) {
            tidySettings = saved
        } else {
            var first = TidySettings()
            first.sortTargets = [userHome.appendingPathComponent("Downloads").path]
            tidySettings = first
        }
        updateEvents(events, now: Date())
        awake.ended = { [weak self] session, reason, date in
            self?.record(.init(kind: .awake, date: date, start: session.start, reason: reason.rawValue))
        }
    }
    @Published var tidySettings: TidySettings {
        didSet {
            guard tidySettings != oldValue else { return }
            if let data = try? JSONEncoder().encode(tidySettings) { preferences.set(data, forKey: "tidySettings") }
            for tab in TidyTab.allCases where tidySettings.needsRescan(tab, since: oldValue) {
                tidyGroups[tab] = nil
                tidyStops[tab]?.set() // Its result would be thrown away; stop reading for it.
            }
            if oldValue.keep != tidySettings.keep { rekeepTidy(.duplicates) }
            if oldValue.versionKeep != tidySettings.versionKeep { rekeepTidy(.versions) }
            if oldValue.largeOrder != tidySettings.largeOrder { tidyGroups[.large] = tidyGroups[.large].map(tidySettings.largeOrder.arrange) }
            tidyChecked.formIntersection((tidyGroups[tidyTab] ?? []).flatMap { $0.removable.map(\.id) })
        }
    }
    @Published var page: Page = .mac
    @Published var appFocus: AppFocus?
    @Published private(set) var login = LoginSnapshot()
    @Published var backgroundTab: BackgroundTab = .login
    @Published var diagnosisTab: DiagnosisTab = .records
    @Published private(set) var loginBusy = false
    @Published private(set) var loginRunning = Set<String>()
    // `sfltool dumpbtm` asks for an administrator password, so it only runs when the user asks for it, and the prompt can be cancelled.
    @Published private(set) var loginFailed = false
    @Published private(set) var sleepRequests: [SleepRequest]?
    @Published private(set) var sleepRequestDate: Date?
    @Published private(set) var ports: [ListeningPort]?
    @Published private(set) var portsDate: Date?
    @Published private(set) var portsBusy = false
    @Published private(set) var toolStorage: ToolStorage? // Sizes to show on the build cache page. Never candidates.
    @Published private(set) var reports: ReportList?
    @Published private(set) var reportsBusy = false
    @Published var history = DiskHistory()
    @Published var disk: VolumePoint?
    @Published private(set) var reclaimable: Int64?
    @Published var scanningFolders = Set<String>()
    @Published var folderErrors = [String: String]()
    @Published var openFolder: URL?
    @Published var apps = [MacApp]() {
        didSet { repeatedBundles = Set(Dictionary(grouping: apps, by: \.bundleKey).filter { $1.count > 1 }.keys) }
    }
    /// Bundle IDs that more than one app on the list has, so a row asks "am I a copy" with one lookup.
    private(set) var repeatedBundles = Set<String>()
    @Published var appSizes = [String: Usage]()
    @Published var running = Set<String>()
    @Published var runningPaths = Set<String>() { didSet { runningFolders = Self.foldersAbove(runningPaths) } }
    /// Every folder above a running app, so a row asks "does an app run inside me" with one lookup.
    private var runningFolders = Set<String>()
    static func foldersAbove(_ paths: Set<String>) -> Set<String> {
        var out = Set<String>()
        for path in paths {
            var rest = Substring(path)
            while let slash = rest.lastIndex(of: "/"), slash > rest.startIndex {
                rest = rest[..<slash]
                if !out.insert(String(rest)).inserted { break } // Its parents are in already.
            }
        }
        return out
    }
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
    private var inTerminal = false
    /// Files are being moved and quitting would stop halfway, before the undo record is written.
    /// Finder and Terminal finish their work without this app.
    var mustFinish: Bool { moving && !emptying && !inTerminal }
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
    @Published var tidyTab = TidyTab.large { didSet { if tidyTab != oldValue { tidyChecked.removeAll() } } }
    @Published var tidyGroups = [TidyTab: [TidyGroup]]() {
        didSet { for tab in TidyTab.allCases where tidyGroups[tab] == nil { tidyScanned[tab] = nil } }
    }
    @Published var tidyScanned = [TidyTab: Date]()
    @Published var tidyBusy = Set<TidyTab>()
    @Published var tidyChecked = Set<String>()
    @Published var tidyReview: TidyReview?
    @Published var editingRules = false
    @Published var tidyLog = TidyLog()
    var tidyStops = [TidyTab: TidyStop]()
    /// Files moved while a scan was reading. The scan may still list them where they were.
    var tidyGone = Set<String>()
    /// Batches that could not be put back this time, so the button reaches the ones before them.
    @Published var undoStuck = Set<Date>()
    @Published var autoStatus: String?
    private var cache = [Page: [Candidate]]()
    private var remainsEpoch = 0
    /// The selected app's rows, kept while another page is shown, like the results of the scan pages.
    private var appRows: (id: String, rows: [Candidate], owners: [URL])?
    private var scanning = Set<Page>()
    private var request = UUID()
    private var inventoryJob: Task<Void, Never>?
    private var trashScan = UUID()
    // Stays off until start() reads the file, so an early capacity refresh cannot replace it.
    private var historyReadable = false
    private var clock: Timer?
    private var diskMenuTimer: Timer?
    private var initialized = false
    // Checks replace these two so that they never read the real home folder or Trash.
    var baseLayout = { Layout() }
    var scanTrash: @Sendable ([TrashItem]) -> TrashState = { TrashBin.scan(known: $0) }
    var layout: Layout {
        var l = baseLayout()
        l.appRoots += appFolders.map { URL(fileURLWithPath: $0) }
        l.projectRoots += projectFolders.map { URL(fileURLWithPath: $0) }
        return l
    }
    /// Folders the user added to the places searched for apps and for projects.
    private(set) var appFolders: [String] {
        get { preferences.stringArray(forKey: "appFolders") ?? [] }
        set { objectWillChange.send(); preferences.set(newValue, forKey: "appFolders") }
    }
    private(set) var projectFolders: [String] {
        get { preferences.stringArray(forKey: "projectFolders") ?? [] }
        set { objectWillChange.send(); preferences.set(newValue, forKey: "projectFolders") }
    }
    var currentApp: MacApp? { apps.first { $0.id == appID } }
    var selected: [Candidate] { candidates.filter { checked.contains($0.id) } }
    /// What removing the app shown takes with it: the app and every file tied to it, already chosen when the app is picked.
    /// Nothing when the app itself stays, because it is open or has a remover of its own. Its settings and data are then picked by hand.
    var removalChoice: Set<String> {
        guard page == .apps, let app = currentApp, !app.protected, !isRunning(app) else { return [] }
        // `moving` is left out: a choice made while other files move is acted on only after they have.
        let free = candidates.filter { lockReason($0) == nil && $0.doubt == nil }
        guard app.source.cask != nil || free.contains(where: { $0.kind == .app }) else { return [] }
        return Set(free.map(\.id))
    }
    func start(memory: MemoryMonitor? = nil, battery: BatteryMonitor? = nil) {
        guard !initialized else { return }
        initialized = true
        care.start(memory: memory, battery: battery)
        if care.measureAtLaunch {
            memory?.startStartup()
            refreshLogin()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        if let battery {
            awake.conditions = { [weak battery] in
                let power = battery?.reading
                return AwakeConditions(pluggedIn: power.flatMap { $0.state == .unknown ? nil : $0.pluggedIn },
                                       level: power?.level, thermal: ProcessInfo.processInfo.thermalState)
            }
            // Published before the monitor holds the new reading.
            battery.$reading.receive(on: RunLoop.main).sink { [weak self] _ in self?.awake.update() }
                .store(in: &workspaceObservers)
        }
        workspace.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.beginSleep(date: Date(), level: BatteryReading.read(profile: nil)?.level)
        }.store(in: &workspaceObservers)
        workspace.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.endSleep(date: Date(), level: BatteryReading.read(profile: nil)?.level)
            self?.observeThermal(ProcessInfo.processInfo.thermalState, at: Date())
            self?.awake.update()
            if self?.showDiskMenu == true || self?.statusDiskVisible == true { self?.refreshCapacityIfStale() }
        }.store(in: &workspaceObservers)
        observeThermal(ProcessInfo.processInfo.thermalState, at: Date())
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self, weak memory] _ in
                self?.observeThermal(ProcessInfo.processInfo.thermalState, at: Date(), cpu: memory?.cpuHistory.last)
                self?.awake.update()
            }.store(in: &workspaceObservers)
        NSApp.appearance = appearance.native
        do {
            let first = !fm.fileExists(atPath: DiskHistory.storage.path)
            history = try DiskHistory.read()
            historyReadable = true
            if first {
                let paths = [URL(fileURLWithPath: "/Applications"), layout.claude.appendingPathComponent("projects"), layout.codex.appendingPathComponent("sessions")]
                history.folders = paths.filter { fm.fileExists(atPath: $0.path) }.map { Watched(path: $0.path) }
            }
        }
        catch {
            historyReadable = false
            notice = Notice(title: "측정 기록 읽기 실패", detail: error.localizedDescription)
        }
        tidyLog = TidyLog.read()
        if let issue = tidyLog.readError {
            notice = Notice(title: "되돌리기 기록 읽기 실패", detail: "새로 옮긴 파일은 앱을 종료하기 전까지만 되돌릴 수 있습니다.\n" + issue)
        }
        tick()
        // Reading free space is nearly free. Anything that walks files waits for the user, except sorting the user scheduled.
        clock = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        clock?.tolerance = 600
        scheduleDiskMenu()
        refreshRunning()
    }
    func record(_ event: HouseEvent) {
        updateEvents(events + [event], now: event.date)
    }
    private func updateEvents(_ values: [HouseEvent], now: Date) {
        let recent = HouseEvent.retained(values, now: now)
        guard events != recent else { return }
        events = recent
        if let data = try? JSONEncoder().encode(events) { preferences.set(data, forKey: "houseEvents") }
    }
    func beginSleep(date: Date, level: Int?) {
        sleepStart = (date, level)
    }
    func endSleep(date: Date, level: Int?) {
        lastWake = date
        lastThermal = nil
        defer { sleepStart = nil }
        guard let start = sleepStart, date > start.date else { return }
        record(.init(kind: .sleep, date: date, start: start.date, before: start.level, after: level))
    }
    func observeThermal(_ state: ProcessInfo.ThermalState, at date: Date, cpu: (date: Date, busy: Double)? = nil) {
        guard sleepStart == nil, state != lastThermal else { return }
        defer { lastThermal = state }
        care.noteThermal(state, at: date)
        guard lastThermal != nil || state != .nominal else { return }
        var percent: Int?
        if let cpu, (0...30).contains(date.timeIntervalSince(cpu.date)), cpu.date > (lastWake ?? .distantPast),
           (0...1).contains(cpu.busy) {
            percent = Int((cpu.busy * 100).rounded())
        }
        record(.init(kind: .thermal, date: date, thermalState: state.rawValue, systemCPU: percent))
    }
    private func scheduleDiskMenu() {
        diskMenuTimer?.invalidate()
        diskMenuTimer = nil
        guard initialized, showDiskMenu || statusDiskVisible else { return }
        refreshCapacityIfStale()
        diskMenuTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshCapacityIfStale() }
        }
        diskMenuTimer?.tolerance = 30
    }
    func save() {
        guard historyReadable else { return }
        do { try history.save() }
        catch { notice = Notice(title: "측정 기록 저장 실패", detail: error.localizedDescription) }
    }
    func tick() {
        updateEvents(events, now: Date())
        autoSortIfDue()
        refreshCapacity()
    }
    func capacityIsStale(now: Date) -> Bool {
        guard let disk else { return true }
        return !(0..<300).contains(now.timeIntervalSince(disk.date))
    }
    func refreshCapacityIfStale() {
        if initialized && capacityIsStale(now: Date()) { refreshCapacity() }
    }
    func refreshCapacity() {
        if let point = VolumePoint.read(), point.valid {
            disk = point
            Task {
                let extra = await Task.detached(priority: .utility) { ReclaimableSpace.read() }.value
                if disk?.date == point.date { reclaimable = extra }
            }
            care.checkSpace(point)
            if let last = history.points.last, last.date > point.date { history.points.removeAll { $0.date > point.date } }
            if history.points.last.map({ point.date.timeIntervalSince($0.date) >= 55 }) ?? true {
                history.sample(point)
                save()
            }
        }
    }
    func refreshOverview() {
        refreshCapacity()
        history.folders.forEach { measure($0.url) }
    }
    private var resolvedBundles = [URL: String]()
    func refreshRunning() {
        let open = NSWorkspace.shared.runningApplications
        let bundles = Set(open.compactMap { $0.bundleIdentifier?.lowercased() })
        // Following links asks the disk about every folder on the way. An app keeps its answer while it runs.
        var known = [URL: String]()
        for url in Set(open.compactMap(\.bundleURL)) { known[url] = resolvedBundles[url] ?? url.resolvingSymlinksInPath().path }
        resolvedBundles = known
        let paths = Set(known.values)
        // Helpers without a window come and go too. Do not redraw for them.
        guard running != bundles || runningPaths != paths else { return }
        let wasOpen = currentApp.map(isRunning) ?? false
        running = bundles
        runningPaths = paths
        // Quitting the app shown is the step before removing it. Rows picked by hand meanwhile are left as they are.
        if wasOpen, checked.isEmpty, !loading { checked = removalChoice }
        // The app of a chosen row may have been opened since. Its checkbox is locked now, so it could not be cleared by hand.
        if !checked.isEmpty { checked.subtract(candidates.filter { checked.contains($0.id) && lockReason($0) != nil }.map(\.id)) }
        if !checkedApps.isEmpty { checkedApps.subtract(apps.filter { checkedApps.contains($0.id) && appLock($0) != nil }.map(\.id)) }
    }
    func refreshLogin(readRegistered: Bool = false) {
        guard !loginBusy else { return }
        loginBusy = true
        loginFailed = false
        let locations = layout
        Task {
            let local = await Task.detached(priority: .utility) { LoginEntry.local(locations) }.value
            login.update(local: local)
            if readRegistered {
                let read = await Task.detached(priority: .utility) { LoginEntry.registered() }.value
                loginFailed = read == nil
                login.update(local: local, read: read)
            }
            loginRunning = Set(NSWorkspace.shared.runningApplications.flatMap {
                [$0.bundleURL, $0.executableURL].compactMap { $0?.standardizedFileURL.path }
            })
            loginBusy = false
        }
    }
    func refreshSleepRequests() {
        Task {
            sleepRequests = await Task.detached(priority: .utility) { SleepRequest.read() }.value
            sleepRequestDate = Date()
        }
    }
    func refreshPorts() {
        guard !portsBusy else { return }
        portsBusy = true
        Task {
            ports = await Task.detached(priority: .userInitiated) { ListeningPort.list() }.value
            portsDate = Date()
            portsBusy = false
        }
    }
    func refreshReports() {
        guard !reportsBusy else { return }
        reportsBusy = true
        Task {
            reports = await Task.detached(priority: .userInitiated) { ReportList.read() }.value
            reportsBusy = false
        }
    }
    func stopPort(_ row: ListeningPort) {
        guard !portsBusy else { return }
        portsBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { ListeningPort.stop(row) }.value
            ports = await Task.detached(priority: .userInitiated) { ListeningPort.list() }.value
            portsDate = Date()
            portsBusy = false
            switch result {
            case .stopped: break // The row leaves the list; a dialog would only repeat that.
            case .changed: notice = Notice(title: "종료하지 않음", detail: "\(row.port)번 포트를 쓰는 프로세스가 바뀌었습니다. 새 목록을 확인하세요.")
            case .refused: notice = Notice(title: "종료할 수 없음", detail: row.name + "에 종료를 요청하지 못했습니다.")
            case .stillOpen: notice = Notice(title: "\(row.port)번 포트가 아직 열려 있음",
                                             detail: "종료를 요청했지만 3초 안에 닫히지 않았습니다. 종료 중이거나, brew services 같은 관리 도구가 다시 실행했을 수 있습니다.")
            }
        }
    }
    func isRunning(_ app: MacApp) -> Bool { app.placement.stray ? runningPaths.contains(app.id) : running.contains(app.bundleKey) }
    func copies(of app: MacApp) -> [MacApp] { apps.filter { $0.bundleKey == app.bundleKey && $0.id != app.id } }
    @discardableResult
    func pickFolder(appRoot: Bool = false, projectRoot: Bool = false) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = projectRoot ? "프로젝트 폴더 추가" : appRoot ? "검색 폴더 추가" : "폴더 추가"
        guard panel.runModal() == .OK, let url = panel.url?.resolvingSymlinksInPath().standardizedFileURL else { return false }
        if appRoot {
            if !layout.appRoots.contains(where: { $0.path == url.path }) { appFolders.append(url.path) }
            discover()
        } else if projectRoot {
            if !layout.projectRoots.contains(where: { $0.path == url.path }) { projectFolders.append(url.path) }
            reloadCandidates()
        } else {
            watchFolder(url)
        }
        return true
    }
    func removeAppFolder(_ path: String) {
        appFolders.removeAll { $0 == path }
        discover()
    }
    func removeProjectFolder(_ path: String) {
        projectFolders.removeAll { $0 == path }
        if page == .dev, scannedAt[.dev] != nil { reloadCandidates() }
    }
    func watchFolder(_ url: URL) {
        guard !history.folders.contains(where: { $0.path == url.path }) else { return }
        history.folders.append(Watched(path: url.path))
        save()
        measure(url)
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
        if p == .apps, let kept = appRows, kept.id == appID, !apps.isEmpty {
            request = UUID()
            candidates = kept.rows
            outsideOwners = kept.owners
            loading = false
            checked = removalChoice
        } else { reloadCandidates() }
        if p == .apps && apps.isEmpty { discover() }
        if p == .trash { refreshTrash() } // Finder and other apps use the Trash too.
    }
    private func scan(_ p: Page) {
        if page == p { checked.removeAll(); candidates = []; loading = true }
        guard scanning.insert(p).inserted else { return }
        let locations = layout, epoch = remainsEpoch
        Task {
            let storage = p == .dev ? Task.detached(priority: .userInitiated) { ToolStorage.read(locations) } : nil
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
            if let storage { toolStorage = await storage.value }
            scanning.remove(p)
            // An app was removed while this was reading: the rows may still count it as installed.
            if p == .remains, epoch != remainsEpoch {
                if page == p { scan(p) }
                return
            }
            cache[p] = rows
            scannedAt[p] = Date()
            if page == p { candidates = rows; loading = false }
        }
    }
    /// Removing an app changes what counts as left behind. The list on screen is read again; a hidden one waits for its page.
    func staleRemains() {
        remainsEpoch += 1
        cache[.remains] = nil
        scannedAt[.remains] = nil
        permissions = .unknown
        if page == .remains { scan(.remains) }
    }
    /// Files just moved leave the lists without another scan.
    func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let gone = Set(ids)
        for (p, rows) in cache { cache[p] = rows.filter { !gone.contains($0.id) } }
        appRows?.rows.removeAll { gone.contains($0.id) }
        candidates.removeAll { gone.contains($0.id) }
        checked.subtract(gone)
        staleTrash()
    }
    private func staleTrash() {
        trash = TrashState.unknown
        trashScan = UUID() // A scan under way read the Trash before this change.
        if page == .trash { refreshTrash() }
    }
    /// The list stays while it is read again.
    func refreshTrash(remeasure: Bool = false) {
        guard !trashBusy else { return }
        trashBusy = true
        let known = remeasure ? [] : trash.items
        Task {
            let scan = trashScan, read = scanTrash
            let found = await Task.detached(priority: .userInitiated) { read(known) }.value
            trashBusy = false
            if scan == trashScan { trash = found } else if page == .trash { refreshTrash() }
        }
    }
    /// A Trash that could not be listed may still be emptied; an empty one, or one being read, may not.
    var canEmptyTrash: Bool {
        if moving || trashBusy { return false }
        if case .ready(let items) = trash { return !items.isEmpty }
        return true
    }
    /// Files may have been put in the Trash since it was listed, and erasing cannot be undone.
    func askToEmptyTrash() {
        guard canEmptyTrash else { return }
        confirmEmpty = true
        refreshTrash()
    }
    func emptyTrash() {
        guard canEmptyTrash else { return }
        confirmEmpty = false
        moving = true // Nothing may be moved into the trash while it is being emptied.
        emptying = true
        let before = VolumePoint.read()
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try TrashBin.empty() } }.value
            moving = false
            emptying = false
            tick()
            staleTrash()
            switch result {
            case .success:
                let after = VolumePoint.read()
                record(.init(kind: .empty, date: Date(), bytes: before.flatMap { b in after.map { $0.free - b.free } }))
                let space = before.flatMap { b in after.map { "여유 공간 " + diskText(b.free) + " → " + diskText($0.free) + "\n" } } ?? ""
                notice = Notice(title: "휴지통 비우기 완료", detail: space + "여유 공간이 갱신되기까지 몇 분 걸릴 수 있습니다.")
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
            notice = Notice(title: "앱 \(report.cleared.count)개 권한 초기화",
                            detail: report.failed.isEmpty ? "권한 기록에서 삭제를 확인했습니다." : "지우지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n"))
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
            let shown = appID
            apps = found
            checkedApps.formIntersection(found.map(\.id))
            if !found.contains(where: { $0.id == appID }) {
                appID = found.first(where: { !$0.protected })?.id ?? found.first?.id
            }
            inventoryBusy = false
            appRows = nil
            // Rows still being read were never on screen, so there is no selection of the user's to keep.
            if page == .apps { reloadCandidates(keeping: appID == shown && !loading ? checked : nil) }
            let unsized = remeasure ? found : found.filter { appSizes[$0.id] == nil }
            // Every change to the sizes redraws the whole window, so they are shown a few times a second at most.
            var pending = [String: Usage](), shownAt = ContinuousClock.now
            for group in stride(from: 0, to: unsized.count, by: 6) {
                guard !Task.isCancelled else { return }
                let batch = Array(unsized[group..<min(group + 6, unsized.count)])
                let sizes = await Task.detached(priority: .utility) {
                    Dictionary(uniqueKeysWithValues: parallelMap(batch) { ($0.id, Usage($0.url)) })
                }.value
                guard !Task.isCancelled else { return }
                pending.merge(sizes) { _, updated in updated }
                if ContinuousClock.now - shownAt >= .milliseconds(400) || group + 6 >= unsized.count {
                    appSizes.merge(pending) { _, updated in updated }
                    pending.removeAll()
                    shownAt = .now
                }
            }
        }
    }
    func selectApp(_ id: String) { appID = id; reloadCandidates() }
    /// `selection` survives a refresh of the same app, for the rows that are still there. Without one, an app starts with `removalChoice`.
    func reloadCandidates(keeping selection: Set<String>? = nil) {
        if page.scans { scan(page); return }
        let token = UUID()
        request = token
        checked.removeAll()
        candidates = []
        outsideOwners = []
        if page == .apps { appRows = nil } // Leaving the page empties the list on screen, not what was read for it.
        let target = page, app = currentApp, known = apps, locations = layout
        guard target == .apps, app != nil else { loading = false; return }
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
            checked = selection.map { kept in Set(rows.filter { kept.contains($0.id) && lockReason($0) == nil }.map(\.id)) } ?? removalChoice
            outsideOwners = owners
            if let app { appRows = (app.id, rows, owners) }
        }
    }
    func lockReason(_ item: Candidate) -> String? {
        if let id = item.ownerID, running.contains(id.lowercased()) { return "앱 실행 중" }
        // Called for every row on each redraw; building the path once keeps long lists responsive.
        let path = item.id
        if runningPaths.contains(path) || (item.stamp.directory && runningFolders.contains(path)) { return "이 위치의 앱 실행 중" }
        return item.recentUse
    }
    func eligible(_ item: Candidate) -> Bool { !moving && lockReason(item) == nil }
    /// A doubtful leftover has to be picked by itself, like a doubtful permission.
    func bulk(_ item: Candidate) -> Bool { eligible(item) && item.doubt == nil }
    func toggle(_ c: Candidate) {
        guard eligible(c) else { return }
        if !checked.insert(c.id).inserted { checked.remove(c.id) }
    }
    func toggleSet(_ items: [Candidate]) {
        let ids = Set(items.filter(bulk).map(\.id))
        // Clearing takes the doubtful ones with it; they may have been picked by hand.
        if ids.isEmpty || ids.isSubset(of: checked) { checked.subtract(items.filter(eligible).map(\.id)) } else { checked.formUnion(ids) }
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
            if items.isEmpty { notice = Notice(title: "이동할 앱 없음", detail: "선택한 앱이 이동되거나 변경됐습니다. 목록을 새로 고치세요.") }
            else { review = Review(items: items) }
        }
    }
    func reviewCask(_ app: MacApp) {
        guard !moving, let cask = app.source.cask, let stamp = Stamp(app.id) else { return }
        let affected = apps.filter { $0.source.cask == cask }.map(\.name)
        let extras = selected.filter { $0.origin == .app(app.id) && $0.kind != .app }
        caskReview = CaskReview(app: app, stamp: stamp, affectedApps: affected, extras: extras, missing: cask.missingScripts)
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
        inTerminal = plan.app.source.cask?.attention == true
        let locations = layout
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try await locations.removeCask(plan, permissions: clearPermissions ? .live : nil) }.value
                let details = "Cask를 제거했습니다. 함께 휴지통으로 옮긴 파일 " + String(result.moved.count) + "개."
                record(.init(kind: .uninstall, date: Date(), count: result.moved.count))
                notice = Notice(title: plan.app.name + " 제거 완료", detail: ([details] + result.notes + result.failed).joined(separator: "\n"), trashed: !result.moved.isEmpty)
            } catch { notice = Notice(title: "Homebrew 제거 결과 확인", detail: error.localizedDescription) }
            moving = false
            inTerminal = false
            staleRemains()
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
                            detail: report.notes.map { $0 + "\n" }.joined() + (report.failed.isEmpty ? "휴지통을 비우기 전까지 Finder에서 복원할 수 있습니다."
                                : "이동하지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n")),
                            trashed: !report.moved.isEmpty)
            forget(report.moved)
            if let event = HouseEvent.trashed(report.moved, items: items) { record(event) }
            if items.contains(where: { $0.kind == .app }) { staleRemains() }
            // The page may have changed while files were moving; the app list is shared by several of them.
            if page == .apps || items.contains(where: { $0.kind == .app }) { discover(remeasure: false) }
            tick()
        }
    }
}

// MARK: Folder tidying
extension HouseModel {
    /// Downloads, Documents, Desktop, watched folders and added folders that may be tidied, in that order.
    var tidyScope: [URL] {
        let l = layout
        var seen = Set<String>()
        let all = l.standardTidyRoots + history.folders.map(\.url) + tidySettings.extra.map { URL(fileURLWithPath: $0) }
        return all.map(\.standardizedFileURL).filter { seen.insert($0.path).inserted && l.tidyRefusal($0) == nil }
    }
    var activeTidyRoots: [URL] { tidyScope.filter { !tidySettings.off.contains($0.path) } }
    /// Folders that are listed and switched off. A saved entry for a folder no longer listed excludes nothing.
    var inactiveTidyRoots: Set<String> { Set(tidyScope.map(\.path).filter(tidySettings.off.contains)) }
    var sortRoots: [URL] { tidySettings.sortTargets.map { URL(fileURLWithPath: $0) } }
    func toggleTidyRoot(_ url: URL) {
        if let i = tidySettings.off.firstIndex(of: url.path) { tidySettings.off.remove(at: i) } else { tidySettings.off.append(url.path) }
    }
    func toggleSortRoot(_ url: URL) {
        if let i = tidySettings.sortTargets.firstIndex(of: url.path) { tidySettings.sortTargets.remove(at: i) } else { tidySettings.sortTargets.append(url.path) }
    }
    /// Asks for a folder and checks that it may be tidied. `source` holds the files that will be moved into it.
    func chooseTidyFolder(prompt: String, moves: Bool = true, from source: [URL] = []) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL else { return nil }
        guard let reason = layout.tidyRefusal(url) ?? (moves ? Layout.moveRefusal(into: url, from: source) : nil) else { return url }
        // Not a notice: the rule editor is a sheet, and a notice would stay behind it.
        let alert = NSAlert()
        alert.messageText = "선택할 수 없는 폴더"
        alert.informativeText = reason
        alert.runModal()
        return nil
    }
    func addTidyFolder(sort: Bool) {
        guard let url = chooseTidyFolder(prompt: sort ? "분류할 폴더 추가" : "검사할 폴더 추가", moves: sort) else { return }
        if !tidyScope.contains(where: { $0.path == url.path }) { tidySettings.extra.append(url.path) }
        if sort { if !tidySettings.sortTargets.contains(url.path) { tidySettings.sortTargets.append(url.path) } }
        else { tidySettings.off.removeAll { $0 == url.path } }
    }
    func removeTidyFolder(_ url: URL) {
        tidySettings.extra.removeAll { $0 == url.path }
        tidySettings.off.removeAll { $0 == url.path }
        tidySettings.sortTargets.removeAll { $0 == url.path }
    }
    func tidyLock(_ f: TidyFile) -> String? { f.recent ? "방금 바뀐 파일" : nil }
    func scanTidy(_ tab: TidyTab) {
        guard !tidyBusy.contains(tab), !moving else { return }
        let settings = tidySettings, locations = layout
        let roots = tab == .sort ? sortRoots : activeTidyRoots
        guard !roots.isEmpty else {
            notice = Notice(title: "선택한 폴더 없음", detail: tab == .sort ? "분류할 폴더를 먼저 고르세요." : "검사할 폴더를 하나 이상 켜세요.")
            return
        }
        let off = tab == .sort ? [] : inactiveTidyRoots, stop = TidyStop()
        tidyStops[tab] = stop
        tidyBusy.insert(tab)
        if tidyTab == tab { tidyChecked.removeAll() }
        Task {
            let found = await Task.detached(priority: .userInitiated) { locations.tidyGroups(tab, roots: roots, settings: settings, off: off, stop: stop) }.value
            tidyBusy.remove(tab)
            if tidyStops[tab] === stop { tidyStops[tab] = nil }
            let gone = tidyGone
            if tidyBusy.isEmpty { tidyGone.removeAll() }
            guard !stop.isSet, !tidySettings.needsRescan(tab, since: settings),
                  roots == (tab == .sort ? sortRoots : activeTidyRoots) else { return }
            tidyGroups[tab] = gone.isEmpty ? found : Self.dropping(gone, from: found, tab)
            if tab == .large { tidyGroups[tab] = tidyGroups[tab].map(tidySettings.largeOrder.arrange) }
            if tab == .duplicates, settings.keep != tidySettings.keep { rekeepTidy(.duplicates) }
            if tab == .versions, settings.versionKeep != tidySettings.versionKeep { rekeepTidy(.versions) }
            tidyScanned[tab] = Date()
            if tidyTab == tab { tidyChecked.removeAll() }
        }
    }
    /// Takes moved files out of a list. Copies and versions need a kept file and something beside it to stay listed.
    private static func dropping(_ gone: Set<String>, from groups: [TidyGroup], _ tab: TidyTab) -> [TidyGroup] {
        groups.compactMap { g in
            var g = g
            g.files.removeAll { gone.contains($0.id) }
            if tab != .sort && tab != .large && (g.files.count < 2 || g.keepers.isEmpty) { return nil }
            return g.files.isEmpty ? nil : g
        }
    }
    /// Reorders kept files after a keep setting changes, without reading the disk again.
    /// Only the list that setting belongs to: the other one may hold files the user marked to stay.
    private func rekeepTidy(_ tab: TidyTab) {
        let l = layout, s = tidySettings
        guard let groups = tidyGroups[tab] else { return }
        tidyGroups[tab] = groups.map { g in
            var g = g
            if tab == .duplicates {
                g.files = l.keepOrder(g.files, s.keep)
                g.keep = [g.files[0].id]
            } else {
                g.keep = Set(g.files.sorted { $0.modified > $1.modified }.prefix(s.versionKeep).map(\.id))
            }
            return g
        }
    }
    /// Duplicates keep exactly one copy; versions keep any number but at least one.
    func setKept(_ file: TidyFile, in groupID: String) {
        guard var groups = tidyGroups[tidyTab], let i = groups.firstIndex(where: { $0.id == groupID }) else { return }
        if tidyTab == .duplicates {
            groups[i].keep = [file.id]
        } else if groups[i].keep.contains(file.id) {
            guard groups[i].keep.count > 1 else { return }
            groups[i].keep.remove(file.id)
        } else {
            groups[i].keep.insert(file.id)
        }
        tidyChecked.subtract(groups[i].keep)
        tidyGroups[tidyTab] = groups
    }
    func toggleTidy(_ files: [TidyFile]) {
        let ids = Set(files.filter { tidyLock($0) == nil }.map(\.id))
        if ids.isSubset(of: tidyChecked) { tidyChecked.subtract(ids) } else { tidyChecked.formUnion(ids) }
    }
    func reviewTidy() {
        guard !moving else { return }
        let s = tidySettings, l = layout, tab = tidyTab
        var items = [TidyItem]()
        for g in tidyGroups[tab] ?? [] {
            let keeper = g.keepers.first
            for f in g.removable where tidyChecked.contains(f.id) && tidyLock(f) == nil {
                switch tab {
                case .large:
                    items.append(TidyItem(file: f, check: .large(minimum: s.largeMinimum), action: .trash))
                case .duplicates:
                    guard let keeper, let digest = g.digest else { continue }
                    items.append(TidyItem(file: f, check: .duplicate(keeper: keeper, digest: digest), action: .trash))
                case .versions:
                    guard let keeper, let key = g.key else { continue }
                    let action: TidyAction
                    if s.versionAction == .trash { action = .trash }
                    else if let folder = l.backupFolder(for: f, s) { action = .move(folder) }
                    else {
                        notice = Notice(title: "백업 위치를 확인하세요", detail: s.versionAction == .backupHere ? "백업 폴더 이름은 점으로 시작하거나 /를 포함할 수 없습니다." : "정리할 폴더 밖에서 백업할 폴더를 고르세요. 앱이나 개발 프로젝트 안은 고를 수 없습니다.")
                        return
                    }
                    items.append(TidyItem(file: f, check: .version(keeper: keeper, key: key), action: action))
                case .sort:
                    guard let folder = g.destination else { continue }
                    items.append(TidyItem(file: f, check: .sort(destination: folder), action: .move(folder)))
                }
            }
        }
        if !items.isEmpty { tidyReview = TidyReview(tab: tab, items: items) }
    }
    func submitTidy(_ review: TidyReview) {
        guard !moving, !review.items.isEmpty else { return }
        tidyReview = nil
        moving = true
        let settings = tidySettings, roots = review.tab == .sort ? sortRoots : activeTidyRoots
        let locations = layout, off = inactiveTidyRoots
        Task {
            let report = await Task.detached(priority: .userInitiated) { locations.applyTidy(review.items, settings: settings, roots: roots, off: off) }.value
            moving = false
            if !report.trashed.isEmpty {
                let paths = Set(report.trashed)
                let bytes = review.items.filter { paths.contains($0.file.id) }.reduce(Int64(0)) { $0 + $1.file.size }
                record(.init(kind: .trash, date: Date(), count: paths.count, bytes: bytes))
            }
            let logError = finishTidy(report, auto: false)
            let parts = [report.trashed.isEmpty ? nil : "휴지통으로 \(report.trashed.count)개", report.moved.isEmpty ? nil : "폴더로 \(report.moved.count)개"].compactMap { $0 }
            var detail = [String]()
            if !report.trashed.isEmpty { detail.append("휴지통을 비우기 전까지 복원할 수 있습니다.") }
            if !report.moved.isEmpty { detail.append("폴더 정리 › 되돌리기에서 복원할 수 있습니다.") }
            if let logError { detail.append(logError) }
            if !report.failed.isEmpty { detail.append("정리하지 못한 항목 \(report.failed.count)개\n\n" + report.failed.joined(separator: "\n")) }
            notice = Notice(title: parts.isEmpty ? "이동한 파일 없음" : parts.joined(separator: ", ") + " 정리 완료",
                            detail: detail.joined(separator: "\n"), trashed: !report.trashed.isEmpty)
        }
    }
    /// Takes handled files out of every list and remembers the moves for undo.
    func finishTidy(_ report: TidyReport, auto: Bool) -> String? {
        let gone = Set(report.trashed + report.moved.map(\.from))
        if !gone.isEmpty {
            for (tab, groups) in tidyGroups { tidyGroups[tab] = Self.dropping(gone, from: groups, tab) }
            tidyChecked.subtract(gone)
            if !tidyBusy.isEmpty { tidyGone.formUnion(gone) }
        }
        if !report.trashed.isEmpty { staleTrash() }
        if !report.moved.isEmpty {
            record(.init(kind: auto ? .autoSort : .sort, date: Date(), count: report.moved.count))
            tidyLog.add(TidyBatch(date: Date(), auto: auto, moves: report.moved))
            do { try tidyLog.write() }
            catch { return "되돌리기 기록을 저장하지 못했습니다. 앱을 종료하기 전까지만 되돌릴 수 있습니다.\n" + error.localizedDescription }
        }
        return nil
    }
    /// The batch the undo button puts back: the newest one that has not just failed.
    var undoBatch: TidyBatch? { tidyLog.batches.last { !undoStuck.contains($0.date) } }
    func undoTidy() {
        guard !moving, let batch = undoBatch else { return }
        moving = true
        let movedOn = Set(tidyLog.batches.filter { $0.date > batch.date }.flatMap { $0.moves.map(\.from) })
        Task {
            let (result, left) = await Task.detached(priority: .userInitiated) { () -> ((restored: [TidyMove], failed: [String]), [TidyMove]) in
                let result = TidyLog.undo(batch.moves)
                return (result, TidyLog.unrestored(batch.moves, restored: result.restored, movedOn: movedOn))
            }.value
            moving = false
            if let i = tidyLog.batches.lastIndex(where: { $0.date == batch.date }) {
                if left.isEmpty { tidyLog.batches.remove(at: i) } else { tidyLog.batches[i].moves = left }
            }
            // A batch that gave nothing back would fail the same way again and keep the older ones out of reach.
            if result.restored.isEmpty && !left.isEmpty { undoStuck.insert(batch.date) } else { undoStuck.remove(batch.date) }
            if !result.restored.isEmpty { record(.init(kind: .undo, date: Date(), count: result.restored.count)) }
            var detail = result.failed.isEmpty ? dayTime(batch.date) + (batch.auto ? " 자동 분류로" : "에") + " 옮긴 파일을 모두 복원했습니다."
                : "돌려놓지 못한 파일 \(result.failed.count)개\n\n" + result.failed.joined(separator: "\n")
            if undoStuck.contains(batch.date) {
                // With every batch tried, start again from the newest.
                if tidyLog.batches.allSatisfy({ undoStuck.contains($0.date) }) { undoStuck.removeAll() }
                else { detail += "\n\n이 묶음은 기록에 남겨 두었습니다. 되돌리기를 다시 누르면 그 전에 옮긴 묶음을 복원합니다." }
            }
            do { try tidyLog.write() }
            catch { detail += "\n\n되돌리기 기록을 저장하지 못했습니다. " + error.localizedDescription }
            // Paths in the lists are stale now; the files are back where a new scan will find them.
            for stop in tidyStops.values { stop.set() }
            tidyGone.removeAll()
            tidyGroups = [:]
            tidyChecked.removeAll()
            notice = Notice(title: "\(result.restored.count)개 복원", detail: detail)
        }
    }
    /// Why sorting that is switched on moves nothing. Nil while it can, or while it is off.
    var autoSortIssue: String? {
        guard tidySettings.autoSort > 0 else { return nil }
        if tidyLog.readError != nil { return "되돌리기 기록을 읽지 못함" }
        if tidySettings.sortTargets.isEmpty { return "분류할 폴더 없음" }
        return tidySettings.others || tidySettings.rules.contains(where: \.on) ? nil : "켜진 규칙 없음"
    }
    /// Sorting the user scheduled. Checked on launch and with the hourly free-space reading.
    func autoSortIfDue(now: Date = Date()) {
        // Without a readable undo log, unattended moves could not be put back after quitting.
        guard tidyLog.readError == nil, tidySettings.autoDue(now), !moving, !tidyBusy.contains(.sort) else { return }
        tidySettings.lastAuto = now
        let settings = tidySettings, locations = layout
        moving = true
        Task {
            let report = await Task.detached(priority: .utility) { locations.autoSort(settings) }.value
            moving = false
            if let issue = finishTidy(report, auto: true) { notice = Notice(title: "자동 분류 기록 저장 실패", detail: issue) }
            if !report.moved.isEmpty { tidyGroups[.sort] = nil }
            autoStatus = dayTime(Date()) + " · " + (report.moved.isEmpty ? "옮길 파일 없음" : "\(report.moved.count)개 옮김")
                + (report.failed.isEmpty ? "" : " · 건너뜀 \(report.failed.count)개")
        }
    }
}
