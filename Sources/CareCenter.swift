import AppKit
import Combine
import ServiceManagement
import UserNotifications

enum CareSection: String, CaseIterable {
    case week = "주간 리포트", backup = "백업과 복원", storage = "공간 경고", drives = "디스크 상태"
    case updates = "업데이트", startup = "시작 부하", network = "연결 품질", developer = "개발 환경"

    var icon: String {
        switch self {
        case .week: return "calendar"
        case .backup: return "clock.arrow.circlepath"
        case .storage: return "bell.badge"
        case .drives: return "externaldrive"
        case .updates: return "arrow.down.app"
        case .startup: return "speedometer"
        case .network: return "network"
        case .developer: return "hammer"
        }
    }
}

@MainActor final class CareCenter: ObservableObject {
    @Published var section = CareSection.week
    @Published private(set) var busy = Set<CareSection>()
    @Published private(set) var errors = [CareSection: String]()
    @Published private(set) var week = CareWeek()
    @Published private(set) var warning = SpaceWarning()
    @Published private(set) var backup: BackupStatus?
    @Published private(set) var backupMessage: String?
    @Published private(set) var drives: [DriveStatus]?
    @Published private(set) var driveLog = DriveLog()
    @Published private(set) var updates: UpdateCheck?
    @Published private(set) var storeVersions = [String: String]()
    @Published private(set) var quality: LinkQuality?
    @Published private(set) var tools: [ToolFootprint]?
    @Published private(set) var toolDate: Date?
    @Published private(set) var measureAtLaunch: Bool
    @Published private(set) var loginState: SMAppService.Status = .notRegistered
    private var observers = Set<AnyCancellable>()
    private var spaceRequest: UUID?
    private let preferences: UserDefaults

    init(preferences: UserDefaults) {
        self.preferences = preferences
        measureAtLaunch = preferences.bool(forKey: "careLaunch")
        if let data = preferences.data(forKey: "careWeek"), var old = try? JSONDecoder().decode(CareWeek.self, from: data) {
            old.trim(Date())
            week = old
            preferences.set(try? JSONEncoder().encode(old), forKey: "careWeek")
        }
        if let data = preferences.data(forKey: "spaceWarning"),
           let saved = try? JSONDecoder().decode(SpaceWarning.self, from: data), SpaceWarning.choices.contains(saved.percent) {
            warning = saved
        }
    }

    func start(memory: MemoryMonitor?, battery: BatteryMonitor?) {
        guard observers.isEmpty else { return }
        if let memory {
            memory.$reading.compactMap { $0 }.sink { [weak self] value in
                self?.aggregate(value.date, pressure: value.pressure, thermal: ProcessInfo.processInfo.thermalState)
            }.store(in: &observers)
        }
        if let battery {
            battery.$points.dropFirst().sink { [weak self] points in
                guard points.count >= 2, let last = points.last else { return }
                self?.aggregate(last.date, battery: (points[points.count - 2], last))
            }.store(in: &observers)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] note in
                guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
                self?.driveLog.note(url, mounted: name == NSWorkspace.didMountNotification)
                self?.drives = nil
            }.store(in: &observers)
        }
    }

    func noteThermal(_ value: ProcessInfo.ThermalState, at date: Date) { aggregate(date, thermal: value) }

    private func aggregate(_ date: Date, pressure: MemoryPressure? = nil, thermal: ProcessInfo.ThermalState? = nil,
                           battery: (BatteryPoint, BatteryPoint)? = nil) {
        var next = week
        guard next.observe(date: date, pressure: pressure, thermal: thermal, battery: battery) else { return }
        week = next
        preferences.set(try? JSONEncoder().encode(next), forKey: "careWeek")
    }

    func configureSpace(_ percent: Int, authorize: () async -> Bool = requestHouseNotifications) async {
        guard SpaceWarning.choices.contains(percent), percent != warning.percent, begin(.storage) else { return }
        defer { busy.remove(.storage) }
        if percent != 0 {
            guard await authorize() else { errors[.storage] = "시스템 설정에서 알림을 허용하세요."; return }
        }
        saveWarning(SpaceWarning(percent: percent))
    }

    private func saveWarning(_ value: SpaceWarning) {
        spaceRequest = nil
        warning = value
        preferences.set(try? JSONEncoder().encode(warning), forKey: "spaceWarning")
    }

    @discardableResult
    func checkSpace(_ point: VolumePoint, deliver: @escaping @MainActor (UNNotificationRequest) async throws -> Void = {
        try await UNUserNotificationCenter.current().add($0)
    }) -> Task<Void, Never>? {
        guard warning.percent > 0 else { return nil }
        var next = warning
        let send = next.check(point)
        guard next != warning else { return nil }
        guard send else { saveWarning(next); return nil }
        // Suppress concurrent duplicates, but persist the latch only after macOS accepts the request.
        let token = UUID()
        spaceRequest = token
        warning = next
        let content = UNMutableNotificationContent()
        content.title = "여유 공간이 \(warning.percent)% 이하예요"
        content.body = diskText(point.free) + " 남음 · 커진 폴더와 휴지통을 확인하세요."
        let request = UNNotificationRequest(identifier: "disk-low", content: content, trigger: nil)
        return Task {
            guard spaceRequest == token else { return }
            do {
                try await deliver(request)
                guard spaceRequest == token else { return }
                saveWarning(next)
                errors[.storage] = nil
            } catch {
                guard spaceRequest == token else { return }
                saveWarning(SpaceWarning(percent: next.percent))
                errors[.storage] = "공간 알림을 보내지 못했어요. 알림 권한을 확인하세요."
            }
        }
    }

    private func begin(_ key: CareSection) -> Bool {
        guard busy.insert(key).inserted else { return false }
        errors[key] = nil
        return true
    }

    func checkBackup(startBackup: Bool = false) {
        guard begin(.backup) else { return }
        backupMessage = nil
        Task {
            if startBackup {
                let ok = await Task.detached { CareProbe.run("/usr/bin/tmutil", ["startbackup"]) != nil }.value
                backupMessage = ok ? "백업 시작을 요청했어요. 완료 여부는 다시 확인하세요." : "시작 요청을 확인하지 못했어요. Time Machine 설정을 확인하세요."
            }
            backup = await Task.detached { BackupStatus.read() }.value
            busy.remove(.backup)
        }
    }

    func checkDrives() {
        guard begin(.drives) else { return }
        let revision = driveLog.revision
        Task {
            defer { busy.remove(.drives) }
            let found = await Task.detached { DriveStatus.list() }.value
            guard driveLog.update(found, ifUnchangedSince: revision) else {
                drives = nil
                errors[.drives] = "확인 중 연결된 디스크가 바뀌었어요. 다시 확인하세요."
                return
            }
            drives = found
        }
    }

    func checkUpdates(_ layout: Layout) {
        guard begin(.updates) else { return }
        Task {
            updates = await Task.detached(priority: .utility) { UpdateCheck.inventory(layout) }.value
            storeVersions = [:]
            busy.remove(.updates)
        }
    }

    func checkHomebrew() {
        guard let current = updates, begin(.updates) else { return }
        Task {
            updates = await Task.detached(priority: .utility) { current.checkingBrew() }.value
            busy.remove(.updates)
        }
    }

    func checkStore(_ app: MacApp) {
        guard app.source.channel == .store, begin(.updates) else { return }
        Task {
            storeVersions[app.id] = await UpdateCheck.lookup(app.bundle) ?? "확인 불가"
            busy.remove(.updates)
        }
    }

    func checkNetwork() {
        guard begin(.network) else { return }
        Task {
            quality = await Task.detached {
                CareProbe.run("/usr/bin/networkQuality", ["-c"], timeout: 60).flatMap(LinkQuality.parse)
            }.value
            if quality == nil { errors[.network] = "측정 결과를 확인하지 못했어요. 연결 상태를 확인하고 다시 시도하세요." }
            busy.remove(.network)
        }
    }

    func checkTools(_ layout: Layout) {
        guard begin(.developer) else { return }
        let apps = NSWorkspace.shared.runningApplications.compactMap(MemoryApp.snapshot)
        Task {
            tools = await Task.detached(priority: .utility) {
                ToolFootprint.list(layout, apps: apps, rows: MemoryProcess.list())
            }.value
            toolDate = Date()
            busy.remove(.developer)
        }
    }

    func setLaunchMeasurement(_ value: Bool) {
        measureAtLaunch = value
        preferences.set(value, forKey: "careLaunch")
    }

    func readLogin() { loginState = SMAppService.mainApp.status }

    func setLogin(_ value: Bool) {
        guard begin(.startup) else { return }
        Task {
            do {
                if value { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { errors[.startup] = "로그인 설정 변경을 확인하지 못했어요. 응용 프로그램 폴더와 시스템 설정을 확인하세요." }
            readLogin()
            busy.remove(.startup)
        }
    }
}
