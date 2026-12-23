import AppKit
import Combine
import IOKit.ps
import UserNotifications

enum BatteryAlert {
    case low, high
    static func crossing(from previous: Int?, to level: Int, pluggedIn: Bool, low: Int, high: Int) -> Self? {
        guard let previous else { return nil }
        if pluggedIn, high > 0, previous < high, level >= high { return .high }
        if !pluggedIn, low > 0, previous > low, level <= low { return .low }
        return nil
    }
}

struct BatterySequence {
    private var last: BatteryPoint?
    private var startsSegment = true

    mutating func observe(_ sample: BatteryReading?, low: Int, high: Int) -> (point: BatteryPoint, alert: BatteryAlert?)? {
        guard let sample, sample.state != .unknown else { return nil }
        // A known change of power source breaks continuity even if its level is missing.
        if let last, last.connected != sample.pluggedIn {
            self.last = nil
            if sample.level == nil { startsSegment = true }
        }
        guard let level = sample.level else { return nil }
        var point = BatteryPoint(date: sample.date, level: level, connected: sample.pluggedIn)
        // A recalibration can happen between two saved samples and disappear during coalescing.
        if startsSegment || last.map({ $0.date > sample.date || (!point.connected && level > $0.level) }) == true {
            point.startsSegment = true
        }
        defer { last = point; startsSegment = false }
        guard let last, last.date < sample.date, last.connection(until: point) != nil else { return (point, nil) }
        return (point, BatteryAlert.crossing(from: last.level, to: level, pluggedIn: point.connected, low: low, high: high))
    }
}

@MainActor final class BatteryMonitor: NSObject, ObservableObject {
    @Published private(set) var reading: BatteryReading?
    @Published private(set) var limit: ChargeLimit?
    @Published private(set) var points: [BatteryPoint] = []
    @Published private(set) var refreshing = false
    @Published private(set) var setting: Int?
    @Published private(set) var limitError: String?
    @Published private(set) var alertError: String?
    @Published private(set) var lowAlert: Int
    @Published private(set) var highAlert: Int
    @Published var showMenu: Bool { didSet { preferences.set(showMenu, forKey: "batteryMenu") } }
    @Published var showPercentage: Bool { didSet { preferences.set(showPercentage, forKey: "batteryPercent") } }
    /// Published because it decides whether the item is in the menu bar (`HouseScenes`).
    @Published private(set) var hasBattery = false
    var menuInserted: Bool {
        get { showMenu && hasBattery }
        // MenuBarExtra echoes its visibility when SwiftUI updates the status item.
        set { if hasBattery && showMenu != newValue { showMenu = newValue } }
    }

    private let preferences: UserDefaults
    private var events: CFRunLoopSource?
    private var observers = Set<AnyCancellable>()
    private var timer: Timer?
    private var profile: BatteryHealth?
    private var profileDate = Date.distantPast
    private var pending = false
    private var sequence = BatterySequence()
    private var generation = 0
    private var sleeping = false

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        showMenu = preferences.object(forKey: "batteryMenu") as? Bool ?? true
        showPercentage = preferences.object(forKey: "batteryPercent") as? Bool ?? true
        lowAlert = preferences.integer(forKey: "batteryLowAlert")
        highAlert = preferences.integer(forKey: "batteryHighAlert")
        if let data = preferences.data(forKey: "batteryPoints"),
           let saved = try? JSONDecoder().decode([BatteryPoint].self, from: data) {
            let now = Date()
            points = Array(saved.filter { (0...100).contains($0.level) && (0...86400).contains(now.timeIntervalSince($0.date)) }
                .sorted { $0.date < $1.date }.suffix(500))
        }
    }

    func start() {
        guard observers.isEmpty else { return }
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in monitor.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            events = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        let center = NotificationCenter.default
        for publisher in [center.publisher(for: NSApplication.didBecomeActiveNotification),
                          center.publisher(for: .NSProcessInfoPowerStateDidChange)] {
            publisher.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &observers)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.setSleeping(true)
        }.store(in: &observers)
        workspace.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.setSleeping(false)
            self?.refresh()
        }.store(in: &observers)
        refresh()
    }
    deinit {
        if let events { CFRunLoopSourceInvalidate(events) }
        timer?.invalidate()
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        generation &+= 1
        sequence = BatterySequence()
    }

    func refresh(health: Bool = false) {
        if health { profileDate = .distantPast; limitError = nil }
        guard !sleeping else { return }
        guard !refreshing, setting == nil else { pending = true; return }
        pending = false
        refreshing = true
        let cached = profile, checkHealth = Date().timeIntervalSince(profileDate) >= 3600
        let token = generation
        Task {
            defer {
                refreshing = false
                if pending { refresh() }
            }
            let (sample, limits, info) = await Task.detached(priority: .utility) { () -> (BatteryReading?, ChargeLimit?, BatteryHealth?) in
                guard var sample = BatteryReading.read(profile: cached) else { return (nil, nil, nil) }
                // A timed-out system_profiler keeps the last good report instead of hiding it for an hour.
                let info = checkHealth ? (BatteryHealth.read() ?? cached) : cached
                if checkHealth { sample = BatteryReading.read(profile: info) ?? sample }
                return (sample, ChargeLimit.read(), info)
            }.value
            guard token == generation else { return }
            if checkHealth { profileDate = Date() }
            if sample != nil { profile = info }
            else if !hasBattery { profileDate = .distantPast }
            limit = limits
            if let (alert, level) = accept(sample) { notify(alert, level: level) }
        }
    }

    func accept(_ sample: BatteryReading?) -> (BatteryAlert, Int)? {
        defer { reading = sample }
        guard let sample else { return nil }
        if timer == nil {
            hasBattery = true
            timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            timer?.tolerance = 30
        }
        guard let (point, alert) = sequence.observe(sample, low: lowAlert, high: highAlert) else { return nil }
        var updated = points
        if BatteryPoint.record(point, in: &updated) {
            points = updated
            if let data = try? JSONEncoder().encode(updated) { preferences.set(data, forKey: "batteryPoints") }
        }
        return alert.map { ($0, point.level) }
    }

    private func notify(_ alert: BatteryAlert, level: Int) {
        let content = UNMutableNotificationContent()
        content.title = alert == .high ? "배터리 \(level)% 충전" : "배터리 \(level)% 남음"
        content.sound = .default
        let request = UNNotificationRequest(identifier: "battery-\(alert)", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { alertError = "알림 전송 실패 · 시스템 설정에서 알림 권한을 확인하세요." }
        }
    }

    func setLimit(_ percent: Int) {
        guard !refreshing, setting == nil, reading != nil, let limit, limit.options.contains(percent), limit.current != percent else { return }
        setting = percent
        limitError = nil
        Task {
            let verified = await Task.detached(priority: .userInitiated) { await limit.apply(percent) }.value
            if !verified { limitError = "한도 변경 여부를 시스템 설정에서 확인하세요." }
            setting = nil
            refresh()
        }
    }

    func setAlert(_ alert: BatteryAlert, level: Int, authorize: () async -> Bool = requestHouseNotifications) async {
        alertError = nil
        if level != 0 {
            guard await authorize() else {
                alertError = "시스템 설정의 알림에서 DachsHouse 알림을 허용하세요."
                return
            }
        }
        if alert == .low { lowAlert = level; preferences.set(level, forKey: "batteryLowAlert") }
        else { highAlert = level; preferences.set(level, forKey: "batteryHighAlert") }
    }
}
