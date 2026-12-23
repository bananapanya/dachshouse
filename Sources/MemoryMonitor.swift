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
    enum Surface { case mac, memory, summary, menu, detail, cpuMenu, dashboard, background, diagnosis, quit, widget, widgetPreview }
    @Published private(set) var diagnostics = Diagnostics()
    @Published private(set) var startup: StartupSession?
    private var startupTimeout: Task<Void, Never>?
    @Published private(set) var growthAlerts = false
    var statusSampling = false {
        didSet { if statusSampling != oldValue { updateSampling(requestCPU: statusSampling) } }
    }
    private var diagnosisTimeout: Task<Void, Never>?
    private var lastAppWalk: Date?
    static let intervals = [2, 5, 10, 30]
    @Published private(set) var reading: MemoryReading?
    @Published private(set) var cpu: CPULoad? {
        didSet {
            guard let cpu else { cpuHistory.removeAll(); return }
            let now = Date()
            if let last = cpuHistory.last, last.date > now { cpuHistory.removeAll() }
            cpuHistory.append((now, cpu.busy))
            // The menu keeps its last twelve observations even at a 30-second sampling interval.
            while cpuHistory.count > 12 && (cpuHistory.count > 120 || now.timeIntervalSince(cpuHistory[0].date) > 120) {
                cpuHistory.removeFirst()
            }
        }
    }
    private(set) var cpuHistory: [(date: Date, busy: Double)] = []
    var cpuSamples: [Double] { cpuHistory.suffix(12).map(\.busy) }
    private(set) var appCPU = AppCPU()
    private(set) var cpuDate: Date?
    @Published private(set) var hardware: HardwareReading?
    private var hardwareCounters: HardwareCounters?
    private var hardwareWarmup: Task<Void, Never>?
    @Published private(set) var history: MemoryHistory
    private(set) var widgetReference = WidgetReference()
    @Published private(set) var processes: [MemoryProcess]?
    @Published private(set) var groups = [MemoryGroup]()
    @Published private(set) var baseline: MemoryBaseline?
    /// A read someone is waiting for: a refresh that was asked for, or the first reading. Timer ticks do not show here.
    @Published private(set) var refreshing = false
    /// A read under way, shown or not.
    private(set) var sampling = false
    @Published private(set) var protectedApps: [String: String]
    @Published private(set) var alerts: [MemoryAlert: Int] = [:]
    @Published private(set) var alertError: String?
    @Published private(set) var quitting = false
    @Published var result: Notice?
    @Published var showCPUMenu: Bool {
        didSet {
            guard oldValue != showCPUMenu else { return }
            preferences.set(showCPUMenu, forKey: "cpuMenu")
            updateSampling(requestCPU: showCPUMenu)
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
    private var cpuUptime: TimeInterval?
    private var cpuWarmup: Task<Void, Never>?
    private var cpuGeneration = 0
    private var observers = Set<AnyCancellable>()
    private var pendingAppRefresh: Bool?
    private var sleeping = false
    /// Displays off, or another account in front: nobody can read a menu bar item.
    private var unseen = Set<String>()
    private var sleepGeneration = 0
    private var pressureThreshold = MemoryThreshold()
    private var usageThreshold = MemoryThreshold()
    private var appThresholds = AppMemoryAlerts()
    var protected: Set<String> { Set(protectedApps.keys) }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        growthAlerts = preferences.bool(forKey: "growthAlerts")
        showCPUMenu = preferences.bool(forKey: "cpuMenu")
        showMenu = preferences.bool(forKey: "memoryMenu")
        menuValue = preferences.string(forKey: "memoryMenuValue").flatMap(MemoryMenuValue.init(rawValue:)) ?? .percent
        let stored = preferences.integer(forKey: "memoryInterval")
        interval = Self.intervals.contains(stored) ? stored : 5
        protectedApps = preferences.dictionary(forKey: "memoryProtected") as? [String: String] ?? [:]
        let points = preferences.data(forKey: "memoryDay").flatMap { try? JSONDecoder().decode([MemoryPoint].self, from: $0) }
        history = MemoryHistory(saved: points ?? [])
        widgetReference = WidgetReference(day: history.day, now: Date())
        for alert in MemoryAlert.allCases {
            let level = preferences.integer(forKey: alert.key)
            if alert.levels.contains(level) { alerts[alert] = level }
        }
    }

    func start() {
        guard observers.isEmpty else { return }
        let events = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        events.setEventHandler { [weak self] in self?.refresh(forceApps: false) }
        events.activate()
        pressureEvents = events
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.setSleeping(true)
        }.store(in: &observers)
        workspace.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.setSleeping(false)
        }.store(in: &observers)
        for (name, reason, hidden) in [(NSWorkspace.screensDidSleepNotification, "screens", true), (NSWorkspace.screensDidWakeNotification, "screens", false),
                                       (NSWorkspace.sessionDidResignActiveNotification, "session", true), (NSWorkspace.sessionDidBecomeActiveNotification, "session", false)] {
            workspace.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in self?.setUnseen(reason, hidden) }.store(in: &observers)
        }
        schedule()
        if reading == nil && !sampling { refresh() }
    }

    deinit {
        timer?.invalidate()
        pressureEvents?.cancel()
        cpuWarmup?.cancel()
        hardwareWarmup?.cancel()
        diagnosisTimeout?.cancel()
        startupTimeout?.cancel()
    }

    /// The menu bar's pace is dropped while nobody can see it. History, alerts and tracked apps keep theirs.
    func setUnseen(_ reason: String, _ hidden: Bool) {
        let before = unseen.isEmpty
        if hidden { unseen.insert(reason) } else { unseen.remove(reason) }
        guard unseen.isEmpty != before else { return }
        schedule()
        if unseen.isEmpty { refresh(forceApps: false) } // The items show the last reading from before the screen went off.
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        sleepGeneration &+= 1
        pendingAppRefresh = nil
        lastAppWalk = nil
        resetCPU()
        resetHardware()
        appCPU.pause()
        interruptDiagnosis()
        stopStartup()
        if !value && !observers.isEmpty { refresh() }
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

    private func updateSampling(requestCPU: Bool = false) {
        if !needsCPU { resetCPU() }
        if !needsHardware { resetHardware() }
        if !showingApps { appCPU.pause(); diagnostics.pauseApps() }
        schedule()
        if (requestCPU || showingData || showingWidget) && !observers.isEmpty {
            refresh(forceApps: showingApps)
        }
    }

    private var showingData: Bool {
        !surfaces.isDisjoint(with: [.menu, .cpuMenu, .dashboard]) ||
            (windowVisible && surfaces.contains { $0 != .widget && $0 != .widgetPreview })
    }
    private var showingWidget: Bool { !surfaces.isDisjoint(with: [.widget, .widgetPreview]) }
    var showingMac: Bool { windowVisible && surfaces.contains(.mac) }
    var needsCPU: Bool {
        showingMac || showCPUMenu || statusSampling || diagnostics.run != nil ||
        (windowVisible && surfaces.contains(.diagnosis)) || !surfaces.isDisjoint(with: [.cpuMenu, .dashboard, .widget, .widgetPreview])
    }
    /// Cores, graphics and drives are read only for the two screens that show them and for a diagnosis.
    var needsHardware: Bool {
        diagnostics.run != nil || (windowVisible && !surfaces.isDisjoint(with: [.mac, .diagnosis]))
    }
    private var showingApps: Bool {
        startup?.active == true || diagnostics.run != nil || surfaces.contains(.menu) ||
        (windowVisible && !surfaces.isDisjoint(with: [.mac, .memory, .detail, .background, .diagnosis, .quit]))
    }
    private var appCadence: TimeInterval? {
        if diagnostics.run != nil { return 2 }
        if startup?.active == true { return showingData ? min(5, TimeInterval(interval)) : 5 }
        if showingApps { return TimeInterval(interval) }
        if alerts[.app] != nil { return 30 }
        return diagnostics.tracked.isEmpty ? nil : 60
    }
    var needsProcesses: Bool { appCadence != nil }
    func shouldListApps(at date: Date, since previous: Date?) -> Bool {
        guard let appCadence else { return false }
        guard appCadence > cadence, let previous else { return true }
        // Allow timer tolerance without turning aggregate widget ticks into full process walks.
        return !(0..<(appCadence * 0.9)).contains(date.timeIntervalSince(previous))
    }
    var cadence: TimeInterval {
        var seconds = appCadence ?? 300
        if showingData { seconds = min(seconds, TimeInterval(interval)) }
        if showingWidget { seconds = min(seconds, 5) }
        if unseen.isEmpty, showMenu || showCPUMenu || statusSampling { seconds = min(seconds, 15) }
        if !alerts.isEmpty { seconds = min(seconds, 30) }
        return seconds
    }

    private func schedule() {
        guard !sleeping else { timer?.invalidate(); timer = nil; return }
        guard !observers.isEmpty, timer?.timeInterval != cadence else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: cadence, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(forceApps: false) }
        }
        timer?.tolerance = cadence * 0.1
    }

    private func resetCPU() {
        diagnostics.resetLoad()
        cpuGeneration &+= 1
        previousCPU = nil
        cpuDate = nil
        cpuWarmup?.cancel()
        if cpu != nil { cpu = nil }
    }

    private func resetHardware() {
        hardwareWarmup?.cancel()
        hardwareCounters = nil
        if hardware != nil { hardware = nil }
    }

    func updateHardware(_ counters: HardwareCounters) {
        // As with the total, two readings a moment apart would compare a handful of ticks. The warm-up below
        // reads on its own, so one can also arrive older than the last.
        if let last = hardwareCounters, counters.uptime - last.uptime < 0.5 { return }
        hardwareWarmup?.cancel()
        let first = hardwareCounters == nil
        hardware = HardwareReading(counters, since: hardwareCounters)
        hardwareCounters = counters
        guard first else { return }
        // Cores and drives need a second reading. Do not leave them empty until the next tick.
        hardwareWarmup = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            let next = await Task.detached(priority: .utility) { HardwareCounters.read() }.value
            guard let self, !Task.isCancelled, self.needsHardware, self.hardwareCounters != nil else { return }
            self.updateHardware(next)
        }
    }

    func updateCPU(_ ticks: CPUTicks?, uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // Two refreshes in a row would divide a few 10 ms ticks and show 0%, 100% or nothing.
        if ticks != nil, previousCPU != nil, let cpuUptime, (0..<0.5).contains(uptime - cpuUptime) { return }
        cpuWarmup?.cancel()
        defer { previousCPU = ticks; cpuUptime = uptime }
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
                self.cpuUptime = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    func refresh(forceApps: Bool = true) {
        guard !sleeping else { return }
        // Publishing this for every timer tick drew each window, widget and menu bar item twice per sample.
        if (forceApps || reading == nil) && !refreshing { refreshing = true }
        guard !sampling else {
            pendingAppRefresh = forceApps || pendingAppRefresh == true
            return
        }
        sampling = true
        let needCPU = needsCPU, needHardware = needsHardware, generation = cpuGeneration, wake = sleepGeneration
        Task {
            defer {
                sampling = false
                if let force = pendingAppRefresh {
                    pendingAppRefresh = nil
                    refresh(forceApps: force)
                }
                if !sampling && refreshing { refreshing = false }
            }
            let (sample, ticks, counters) = await Task.detached(priority: .utility) {
                (MemoryReading.read(), needCPU ? CPUTicks.read() : nil, needHardware ? HardwareCounters.read() : nil)
            }.value
            guard wake == sleepGeneration else { return }
            let capture = sample.map { diagnostics.shouldCapture(MemoryPoint($0)) } ?? false
            let date = sample?.date ?? Date()
            let shouldList = capture || (forceApps && needsProcesses) || shouldListApps(at: date, since: lastAppWalk)
            var rows: [MemoryProcess]?
            var families = [MemoryGroup]()
            var instant: UInt64 = 0
            if shouldList {
                lastAppWalk = date
                let apps = NSWorkspace.shared.runningApplications.compactMap(MemoryApp.snapshot)
                (rows, families, instant) = await Task.detached(priority: .utility) {
                    let instant = mach_absolute_time()
                    let rows = MemoryProcess.list()
                    return (rows, rows.map { MemoryGroup.group($0, apps: apps) } ?? [], instant)
                }.value
                guard wake == sleepGeneration else { return }
            }
            let sampledCPU = needCPU && needsCPU && generation == cpuGeneration
            if sampledCPU { updateCPU(ticks) }
            if let counters, needsHardware { updateHardware(counters) }
            if let sample {
                let point = MemoryPoint(sample, cpuBusy: sampledCPU ? cpu?.busy : nil)
                if history.record(point), let data = try? JSONEncoder().encode(history.day) {
                    widgetReference = WidgetReference(day: history.day, now: sample.date)
                    preferences.set(data, forKey: "memoryDay")
                }
                checkAlerts(sample, apps: rows == nil ? nil : families)
            }
            reading = sample
            if showingApps && shouldList {
                processes = rows
                groups = families
                if rows != nil {
                    appCPU.observe(groups, at: date, instant: instant)
                    if baseline == nil { resetBaseline() }
                    else { baseline?.observe(groups, at: date) }
                } else {
                    appCPU.pause()
                    diagnostics.pauseApps()
                }
            } else if !showingApps && processes != nil {
                processes = nil
                groups = []
            }
            if startup?.active == true {
                startup?.record(rows == nil ? nil : families, cpu: appCPU.current, at: date)
                if startup?.active != true {
                    startupTimeout?.cancel()
                    if !showingApps { appCPU.pause(); diagnostics.pauseApps() }
                    schedule()
                }
            }
            if let sample {
                let wasRunning = diagnostics.run != nil
                let alerts = diagnostics.observe(MemoryPoint(sample), groups: rows == nil ? nil : families,
                    allApps: showingApps, cpu: appCPU.current, busy: sampledCPU ? cpu?.busy : nil, hardware: hardware)
                if growthAlerts && !alerts.isEmpty { sendGrowthAlert(alerts) }
                if wasRunning && diagnostics.run == nil {
                    diagnosisTimeout?.cancel()
                    if !needsCPU { resetCPU() }
                    if !needsHardware { resetHardware() }
                    if !showingApps { appCPU.pause(); diagnostics.pauseApps() }
                }
            }
            // After wake the timer is gone; a single failed reading must not leave it unscheduled.
            schedule()
        }
    }

    func startStartup() {
        guard startup?.active != true else { return }
        startup = StartupSession(start: Date())
        schedule()
        refresh()
        startupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(70)) } catch { return }
            self?.stopStartup()
        }
    }

    func stopStartup() {
        guard startup?.active == true else { return }
        startupTimeout?.cancel()
        startup?.stop()
        updateSampling()
    }

    func startDiagnosis() {
        guard diagnostics.run == nil else { return }
        diagnostics.start()
        schedule()
        refresh()
        diagnosisTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(38)) } catch { return }
            self?.interruptDiagnosis()
        }
    }

    func cancelDiagnosis() {
        diagnosisTimeout?.cancel()
        diagnostics.cancel()
        updateSampling()
    }

    private func interruptDiagnosis() {
        diagnosisTimeout?.cancel()
        if diagnostics.run != nil {
            diagnostics.add(.init(date: Date(), title: "진단 중단", detail: "측정이 끊겼습니다. 다시 시작하세요.", apps: []))
        }
        diagnostics.interrupt()
        if !needsCPU { resetCPU() }
        if !needsHardware { resetHardware() }
        if !showingApps { appCPU.pause() }
        schedule()
    }

    func clearDiagnostics() { diagnostics.clear() }

    func track(_ group: MemoryGroup) {
        diagnostics.toggle(group)
        schedule()
    }
    func untrack(_ id: MemoryProcess.ID) {
        diagnostics.stop(id)
        schedule()
    }

    func enableGrowthAlerts(_ enabled: Bool, authorize: () async -> Bool = requestHouseNotifications) async {
        alertError = nil
        if enabled {
            guard await authorize() else {
                alertError = "시스템 설정에서 DachsHouse 알림을 허용하세요."
                return
            }
        }
        growthAlerts = enabled
        preferences.set(enabled, forKey: "growthAlerts")
    }

    private func sendGrowthAlert(_ names: [String]) {
        let content = UNMutableNotificationContent()
        content.title = "추적 앱의 메모리 사용량 증가"
        content.body = names.joined(separator: ", ") + " · Mac 진단에서 변화를 확인하세요."
        let request = UNNotificationRequest(identifier: "growth", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { alertError = "알림 전송 실패 · 시스템 설정에서 알림 권한을 확인하세요." }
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
            var detail = ["선택한 앱 \(review.groups.count)개 중 \(done)개 종료"]
            if sent.count < review.groups.count { detail.append("건너뜀 \(review.groups.count - sent.count)개 · 이미 종료, 보호 중 또는 요청 불가") }
            if done < sent.count { detail.append("아직 실행 중인 앱 \(sent.count - done)개 · 저장 확인 창을 확인하세요.") }
            if done > 0, let before, let after = MemoryReading.read()?.available {
                detail.append("Mac 전체의 사용 가능 메모리\n\(memoryText(before)) → \(memoryText(after))\n다른 앱의 사용량 변화 포함")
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
            messages.append("메모리 압력 \(sample.pressure.label)")
        }
        if let limit = alerts[.percent], usageThreshold.crossed(value: sample.percent, limit: limit, margin: 3) {
            messages.append("메모리 사용률 \(sample.percent)%")
        }
        if let limit = alerts[.app], let apps {
            for group in appThresholds.crossings(apps, limit: limit, now: sample.date) {
                messages.append("\(group.app.name) 사용량 \(memoryText(group.bytes))")
            }
        }
        guard !messages.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "메모리 알림"
        content.body = messages.joined(separator: " · ")
        content.sound = .default
        let request = UNNotificationRequest(identifier: "memory", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { alertError = "알림 전송 실패 · 시스템 설정에서 알림 권한을 확인하세요." }
        }
    }
}
