import AppKit
import Combine
import UserNotifications

enum MemoryMenuValue: String, CaseIterable {
    case percent = "사용률", used = "사용 중", available = "사용 가능", pressure = "압력"
    func text(_ sample: MemoryReading?) -> String {
        guard let sample else { return "—" }
        switch self {
        case .percent: return "\(sample.percent)%"
        case .used: return memoryText(sample.used)
        case .available: return memoryText(sample.available)
        case .pressure: return sample.pressure.label
        }
    }
}

enum MemoryAlert: String, CaseIterable {
    case pressure, percent, app
    var levels: [Int] {
        switch self {
        case .pressure: return [2, 4]
        case .percent: return [75, 80, 85, 90, 95]
        case .app: return [1, 2, 4, 8, 16, 32]
        }
    }
    var key: String { "memoryAlert-" + rawValue }
    func label(_ level: Int) -> String {
        if level == 0 { return "끔" }
        switch self {
        case .pressure: return level == 2 ? "주의 이상" : "위험"
        case .percent: return "\(level)% 이상"
        case .app: return "\(level) GB 이상"
        }
    }
}

struct MemoryThreshold {
    private var above: Bool?
    mutating func crossed(value: Int, limit: Int, margin: Int = 0, notifyOnFirst: Bool = false) -> Bool {
        guard limit > 0 else { above = nil; return false }
        let notify = (above == false || (above == nil && notifyOnFirst)) && value >= limit
        if above != true || value < limit - margin { above = value >= limit }
        return notify
    }
}

struct AppMemoryAlerts {
    private struct Entry {
        var threshold = MemoryThreshold()
        var seen: Date
    }
    private var entries = [MemoryProcess.ID: Entry]()
    private var initialized = false

    mutating func crossings(_ groups: [MemoryGroup], limit: Int, now: Date) -> [MemoryGroup] {
        var result = [MemoryGroup]()
        for group in groups {
            var entry = entries[group.id] ?? Entry(seen: now)
            if entry.threshold.crossed(value: Int(group.bytes), limit: limit << 30,
                                       margin: 128 << 20, notifyOnFirst: initialized) {
                result.append(group)
            }
            entry.seen = now
            entries[group.id] = entry
        }
        // Refresh live IDs before pruning so sleep or a missed snapshot cannot re-arm them.
        entries = entries.filter { (0..<300).contains(now.timeIntervalSince($0.value.seen)) }
        initialized = true
        return result
    }
}

@MainActor final class MemoryMonitor: ObservableObject {
    enum Surface { case mac, memory, summary, menu, detail, cpuMenu, dashboard, background }
    static let intervals = [2, 5, 10, 30]
    @Published private(set) var reading: MemoryReading?
    @Published private(set) var cpu: CPULoad? {
        didSet {
            guard let cpu else { cpuSamples.removeAll(); return }
            cpuSamples.append(cpu.busy)
            if cpuSamples.count > 12 { cpuSamples.removeFirst() }
        }
    }
    private(set) var cpuSamples = [Double]()
    private(set) var appCPU = AppCPU()
    private(set) var cpuDate: Date?
    @Published private(set) var history: MemoryHistory
    @Published private(set) var processes: [MemoryProcess]?
    @Published private(set) var groups = [MemoryGroup]()
    @Published private(set) var baseline: MemoryBaseline?
    @Published private(set) var refreshing = false
    @Published private(set) var protectedApps: [String: String]
    @Published private(set) var alerts: [MemoryAlert: Int] = [:]
    @Published private(set) var alertError: String?
    @Published private(set) var quitting = false
    @Published var result: Notice?
    @Published var showCPUMenu: Bool {
        didSet {
            guard oldValue != showCPUMenu else { return }
            preferences.set(showCPUMenu, forKey: "cpuMenu")
            updateSampling()
            if showCPUMenu && !showingData && !observers.isEmpty { refresh() }
        }
    }
    var cpuMenuInserted: Bool {
        get { showCPUMenu }
        set { if newValue != showCPUMenu { showCPUMenu = newValue } }
    }
    @Published var showMenu: Bool {
        didSet {
            guard oldValue != showMenu else { return }
            preferences.set(showMenu, forKey: "memoryMenu")
            schedule()
        }
    }
    // MenuBarExtra echoes its binding while updating the scene graph. Do not republish that echo.
    var menuInserted: Bool {
        get { showMenu }
        set { if newValue != showMenu { showMenu = newValue } }
    }
    @Published var menuValue: MemoryMenuValue { didSet { preferences.set(menuValue.rawValue, forKey: "memoryMenuValue") } }
    @Published var interval: Int {
        didSet {
            preferences.set(interval, forKey: "memoryInterval")
            schedule()
        }
    }

    private let preferences: UserDefaults
    private var timer: Timer?
    private var pressureEvents: DispatchSourceMemoryPressure?
    private var surfaces = Set<Surface>()
    private var windowVisible = false
    private var previousCPU: CPUTicks?
    private var cpuWarmup: Task<Void, Never>?
    private var cpuGeneration = 0
    private var observers = Set<AnyCancellable>()
    private var pending = false
    private var pressureThreshold = MemoryThreshold()
    private var usageThreshold = MemoryThreshold()
    private var appThresholds = AppMemoryAlerts()
    var protected: Set<String> { Set(protectedApps.keys) }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        showCPUMenu = preferences.bool(forKey: "cpuMenu")
        showMenu = preferences.bool(forKey: "memoryMenu")
        menuValue = preferences.string(forKey: "memoryMenuValue").flatMap(MemoryMenuValue.init(rawValue:)) ?? .percent
        let stored = preferences.integer(forKey: "memoryInterval")
        interval = Self.intervals.contains(stored) ? stored : 5
        protectedApps = preferences.dictionary(forKey: "memoryProtected") as? [String: String] ?? [:]
        let points = preferences.data(forKey: "memoryDay").flatMap { try? JSONDecoder().decode([MemoryPoint].self, from: $0) }
        history = MemoryHistory(saved: points ?? [])
        for alert in MemoryAlert.allCases {
            let level = preferences.integer(forKey: alert.key)
            if alert.levels.contains(level) { alerts[alert] = level }
        }
    }

    func start() {
        guard observers.isEmpty else { return }
        let events = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        events.setEventHandler { [weak self] in self?.refresh() }
        events.activate()
        pressureEvents = events
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                self?.resetCPU()
                self?.appCPU.pause()
                self?.refresh()
            }.store(in: &observers)
        schedule()
        if reading == nil && !refreshing { refresh() }
    }

    deinit {
        timer?.invalidate()
        pressureEvents?.cancel()
        cpuWarmup?.cancel()
    }

    func setWindowVisible(_ visible: Bool) {
        guard windowVisible != visible else { return }
        windowVisible = visible
        updateSampling()
    }

    func display(_ surface: Surface, visible: Bool) {
        guard surfaces.contains(surface) != visible else { return }
        if visible { surfaces.insert(surface) } else { surfaces.remove(surface) }
        updateSampling()
    }

    private func updateSampling() {
        if !needsCPU { resetCPU() }
        if !showingApps { appCPU.pause() }
        schedule()
        if showingData && !observers.isEmpty { refresh() }
    }

    private var showingData: Bool {
        !surfaces.isDisjoint(with: [.menu, .cpuMenu, .dashboard]) || (windowVisible && !surfaces.isEmpty)
    }
    var showingMac: Bool { windowVisible && surfaces.contains(.mac) }
    var needsCPU: Bool { showingMac || showCPUMenu || !surfaces.isDisjoint(with: [.cpuMenu, .dashboard]) }
    private var showingApps: Bool {
        surfaces.contains(.menu) || (windowVisible && !surfaces.isDisjoint(with: [.mac, .memory, .detail, .background]))
    }
    var needsProcesses: Bool {
        showingApps || alerts[.app] != nil
    }
    var cadence: TimeInterval {
        if showingData { return TimeInterval(interval) }
        if showMenu || showCPUMenu { return 15 }
        return alerts.isEmpty ? 300 : 30
    }

    private func schedule() {
        guard !observers.isEmpty, timer?.timeInterval != cadence else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: cadence, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = cadence * 0.1
    }

    private func resetCPU() {
        cpuGeneration &+= 1
        previousCPU = nil
        cpuDate = nil
        cpuWarmup?.cancel()
        if cpu != nil { cpu = nil }
    }

    private func updateCPU(_ ticks: CPUTicks?) {
        cpuWarmup?.cancel()
        defer { previousCPU = ticks }
        guard let ticks else { cpuDate = nil; cpu = nil; return }
        if let previousCPU {
            cpu = ticks.load(since: previousCPU)
            cpuDate = cpu == nil ? nil : Date()
        } else {
            // A second CPU counter is enough. Avoid a second full process walk.
            cpuWarmup = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                guard let self, self.needsCPU, let next = CPUTicks.read() else { return }
                self.cpu = next.load(since: ticks)
                self.cpuDate = self.cpu == nil ? nil : Date()
                self.previousCPU = next
            }
        }
    }

    func refresh() {
        guard !refreshing else { pending = true; return }
        refreshing = true
        let listApps = needsProcesses
        let apps = listApps ? NSWorkspace.shared.runningApplications.compactMap(MemoryApp.snapshot) : []
        let needCPU = needsCPU, generation = cpuGeneration
        Task {
            let (sample, ticks, rows, families) = await Task.detached(priority: .utility) {
                let rows = listApps ? MemoryProcess.list() : nil
                return (MemoryReading.read(), needCPU ? CPUTicks.read() : nil, rows,
                        rows.map { MemoryGroup.group($0, apps: apps) } ?? [])
            }.value
            if let sample {
                if history.record(MemoryPoint(sample)), let data = try? JSONEncoder().encode(history.day) {
                    preferences.set(data, forKey: "memoryDay")
                }
                checkAlerts(sample, apps: rows == nil ? nil : families)
            }
            if needCPU && needsCPU && generation == cpuGeneration { updateCPU(ticks) }
            reading = sample
            processes = needsProcesses ? rows : nil
            groups = needsProcesses ? families : []
            if showingApps, rows != nil {
                appCPU.observe(groups, at: sample?.date ?? Date())
                if baseline == nil { resetBaseline() }
                else { baseline?.observe(groups, at: sample?.date ?? Date()) }
            } else { appCPU.pause() }
            refreshing = false
            if pending { pending = false; refresh() }
        }
    }

    func resetBaseline() {
        guard let processes else { return }
        baseline = MemoryBaseline(date: reading?.date ?? Date(), rows: processes, groups: groups)
    }

    func protect(_ bundle: String, name: String?) {
        protectedApps[bundle] = name
        preferences.set(protectedApps, forKey: "memoryProtected")
    }

    func quit(_ review: MemoryReview) {
        guard !quitting else { return }
        quitting = true
        let before = MemoryReading.read()?.available
        var requests = [NSRunningApplication]()
        let sent = review.request(protected: protected) { group, force in
            guard let app = group.runningApp(protected: self.protected),
                  force ? app.forceTerminate() : app.terminate() else { return false }
            requests.append(app)
            return true
        }
        Task {
            for _ in 0..<12 where requests.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            let done = requests.filter(\.isTerminated).count
            var detail = ["선택한 앱 \(review.groups.count)개 중 \(done)개가 종료됐어요."]
            if sent.count < review.groups.count { detail.append("이미 종료됐거나 보호 중이거나 요청할 수 없는 앱 \(review.groups.count - sent.count)개를 건너뛰었어요.") }
            if done < sent.count { detail.append("\(sent.count - done)개는 아직 실행 중이에요. 앱에 저장 확인 창이 있는지 확인하세요.") }
            if done > 0, let before, let after = MemoryReading.read()?.available {
                detail.append("Mac 전체의 사용 가능 메모리\n\(memoryText(before)) → \(memoryText(after))\n다른 앱의 사용량 변화도 포함돼요.")
            }
            result = Notice(title: "앱 종료 결과", detail: detail.joined(separator: "\n\n"))
            quitting = false
            refresh()
        }
    }

    func setAlert(_ alert: MemoryAlert, level: Int, authorize: () async -> Bool = requestHouseNotifications) async {
        guard level == 0 || alert.levels.contains(level) else { return }
        alertError = nil
        if level > 0 {
            guard await authorize() else {
                alertError = "시스템 설정의 알림에서 DachsHouse 알림을 허용하세요."
                return
            }
        }
        alerts[alert] = level == 0 ? nil : level
        preferences.set(level, forKey: alert.key)
        switch alert {
        case .pressure: pressureThreshold = MemoryThreshold()
        case .percent: usageThreshold = MemoryThreshold()
        case .app: appThresholds = AppMemoryAlerts()
        }
        schedule()
        refresh()
    }

    private func checkAlerts(_ sample: MemoryReading, apps: [MemoryGroup]?) {
        var messages = [String]()
        if let limit = alerts[.pressure], sample.pressure != .unknown,
           pressureThreshold.crossed(value: Int(sample.pressure.rawValue), limit: limit) {
            messages.append("메모리 압력이 ‘\(sample.pressure.label)’ 단계예요.")
        }
        if let limit = alerts[.percent], usageThreshold.crossed(value: sample.percent, limit: limit, margin: 3) {
            messages.append("전체 메모리의 \(sample.percent)%를 사용 중이에요.")
        }
        if let limit = alerts[.app], let apps {
            for group in appThresholds.crossings(apps, limit: limit, now: sample.date) {
                messages.append("\(group.app.name)에서 \(memoryText(group.bytes))를 사용 중이에요.")
            }
        }
        guard !messages.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "메모리 사용량을 확인하세요"
        content.body = messages.joined(separator: " ")
        content.sound = .default
        let request = UNNotificationRequest(identifier: "memory", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { alertError = "알림을 보내지 못했어요. 시스템 설정에서 알림 권한을 확인하세요." }
        }
    }
}
