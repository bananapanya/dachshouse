import Combine
import Foundation
import IOKit.pwr_mgt

/// Why keeping the Mac awake ended. The raw value is saved with the activity record.
enum AwakeEnd: String {
    case manual, timer, battery, thermal, quit, failed

    var title: String {
        switch self {
        case .manual: return "잠자기 방지 끔"
        case .timer: return "잠자기 방지 시간 종료"
        case .battery: return "배터리 잔량이 낮아 잠자기 방지 해제"
        case .thermal: return "발열이 높아 잠자기 방지 해제"
        case .quit: return "앱 종료로 잠자기 방지 해제"
        case .failed: return "잠자기 방지 켜기 실패"
        }
    }
    /// What the user finds on coming back. Nothing for an end they asked for themselves.
    var note: String? {
        switch self {
        case .manual, .quit: return nil
        case .timer: return "설정한 시간이 지나 해제했습니다."
        case .battery: return "배터리 잔량이 낮아 해제했습니다."
        case .thermal: return "발열이 높아 해제했습니다."
        case .failed: return "macOS가 요청을 받지 않아 켜지 못했습니다."
        }
    }
}

struct AwakeConditions {
    var date = Date()
    /// nil on a Mac without a battery, and while the power source is unknown.
    var pluggedIn: Bool?
    var level: Int?
    var thermal = ProcessInfo.ThermalState.nominal
}

struct AwakeSession: Equatable {
    let start: Date
    /// nil until the user turns it off.
    let end: Date?

    func ending(_ now: AwakeConditions, floor: Int) -> AwakeEnd? {
        if let end, now.date >= end { return .timer }
        if now.thermal == .serious || now.thermal == .critical { return .thermal }
        if floor > 0, now.pluggedIn == false, let level = now.level, level <= floor { return .battery }
        return nil
    }
}

/// The request to macOS, replaceable in checks. macOS drops it when this app ends, however it ends.
struct AwakePower {
    var hold: (_ display: Bool) -> UInt32?
    var release: (UInt32) -> Void

    static let system = Self(hold: { display in
        var id = IOPMAssertionID(0)
        let type = display ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep"
        let made = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                               "DachsHouse keep awake" as CFString, &id)
        return made == kIOReturnSuccess ? id : nil
    }, release: { _ = IOPMAssertionRelease($0) })
}

/// Keeps the Mac awake while the user asked for it, and stops on its own when the battery runs low or the Mac runs hot.
@MainActor final class AwakeKeeper: ObservableObject {
    static let durations = [30, 60, 120, 240, 0]
    static let floors = [0, 10, 20, 30, 50]
    static func label(_ minutes: Int) -> String {
        minutes == 0 ? "끌 때까지" : minutes < 60 ? "\(minutes)분" : "\(minutes / 60)시간"
    }

    @Published private(set) var session: AwakeSession?
    @Published private(set) var last: (reason: AwakeEnd, date: Date)?
    @Published var minutes: Int {
        didSet {
            guard minutes != oldValue else { return }
            preferences.set(minutes, forKey: "awakeMinutes")
            if session != nil { start() }
        }
    }
    @Published var display: Bool { didSet { preferences.set(display, forKey: "awakeDisplay"); update() } }
    /// The battery level, while on battery, at which the session ends. 0 never ends it.
    @Published var floor: Int { didSet { preferences.set(floor, forKey: "awakeFloor"); update() } }
    var conditions: () -> AwakeConditions = { AwakeConditions(thermal: ProcessInfo.processInfo.thermalState) }
    var ended: ((AwakeSession, AwakeEnd, Date) -> Void)?

    private let preferences: UserDefaults
    private let power: AwakePower
    private var held: (id: UInt32, display: Bool)?
    private var timer: Timer?

    var status: String {
        guard let session else { return "꺼짐" }
        guard let end = session.end else { return "끌 때까지 켜 둠" }
        return end.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ko_KR"))) + "까지"
    }

    init(preferences: UserDefaults, power: AwakePower = .system) {
        self.preferences = preferences
        self.power = power
        minutes = (preferences.object(forKey: "awakeMinutes") as? Int).flatMap { Self.durations.contains($0) ? $0 : nil } ?? 60
        display = preferences.bool(forKey: "awakeDisplay")
        floor = (preferences.object(forKey: "awakeFloor") as? Int).flatMap { Self.floors.contains($0) ? $0 : nil } ?? 20
    }

    func start() {
        let now = conditions().date
        session = AwakeSession(start: now, end: minutes > 0 ? now.addingTimeInterval(Double(minutes) * 60) : nil)
        last = nil
        update()
    }

    func stop(_ reason: AwakeEnd = .manual, at date: Date? = nil) {
        guard let old = session else { return }
        session = nil
        timer?.invalidate()
        timer = nil
        if let held { power.release(held.id) }
        held = nil
        let date = date ?? conditions().date
        last = (reason, date)
        ended?(old, reason, date)
    }

    /// Brings the request to macOS and the timer in line with the session and what is measured now.
    func update() {
        guard let session else { return }
        let now = conditions()
        if let reason = session.ending(now, floor: floor) { return stop(reason, at: now.date) }
        if held?.display != display {
            guard let id = power.hold(display) else { return stop(.failed, at: now.date) }
            if let held { power.release(held.id) }
            held = (id, display)
        }
        // Set again each time: a timer does not count the time the Mac slept, and would fire that much late.
        timer?.invalidate()
        timer = session.end.map { end in
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }
}
