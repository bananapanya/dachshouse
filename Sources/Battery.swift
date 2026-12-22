import Foundation
import IOKit.ps

struct BatteryHealth {
    var condition: String?
    var capacity: Int?
    var cycles: Int?

    static func read() -> Self? {
        // macOS's maximum capacity is calibrated and can differ from the raw mAh ratio.
        guard let result = try? runCommand(URL(fileURLWithPath: "/usr/sbin/system_profiler"),
                                           ["SPPowerDataType", "-json", "-timeout", "5"]),
              result.code == 0 else { return nil }
        return parse(result.data)
    }
    static func parse(_ data: Data) -> Self? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["SPPowerDataType"] as? [[String: Any]],
              let info = rows.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let raw = info["sppower_battery_health_maximum_capacity"]
        let value = (raw as? Int) ?? (raw as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
        return Self(condition: info["sppower_battery_health"] as? String,
                    capacity: value.flatMap { (1...100).contains($0) ? $0 : nil },
                    cycles: info["sppower_battery_cycle_count"] as? Int)
    }
    enum Condition: String {
        case normal = "정상", fair = "양호", service = "서비스 권장", unknown = "확인 불가"
    }
    var status: Condition {
        switch condition {
        case kIOPSGoodValue, "Normal": return .normal
        case kIOPSFairValue: return .fair
        case kIOPSPoorValue, kIOPSCheckBatteryValue, kIOPSPermanentFailureValue, "Service Recommended",
             "Replace Soon", "Replace Now", "Service Battery": return .service
        default: return .unknown
        }
    }
}

struct BatteryReading {
    enum State: String {
        case charging = "충전 중", charged = "충전 완료", connected = "전원 연결 · 충전 안 함"
        case discharging = "배터리 사용 중", unknown = "전원 상태 확인 불가"
    }
    let date: Date
    let level: Int?
    let state: State
    let minutes: Int?
    let health: BatteryHealth
    let adapterWatts: Int?
    let voltage: Double?
    let watts: Double?
    let temperature: Double?
    let lowPower: Bool

    var pluggedIn: Bool { state == .charging || state == .charged || state == .connected }
    var levelText: String { level.map { "\($0)%" } ?? "—" }
    var symbol: String {
        if state == .charging { return "battery.100percent.bolt" }
        guard let level else { return "questionmark.circle" }
        return "battery.\(min(4, (level + 12) / 25) * 25)percent"
    }
    var estimate: String? {
        guard let minutes else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        let text = [hours > 0 ? "\(hours)시간" : nil, rest > 0 ? "\(rest)분" : nil].compactMap { $0 }.joined(separator: " ")
        return state == .charging ? "충전 완료까지 약 " + text : "약 " + text + " 남음"
    }

    init?(source: [String: Any], registry: [String: Any] = [:], profile: BatteryHealth? = nil, date: Date = Date()) {
        guard source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              source[kIOPSIsPresentKey] as? Bool != false else { return nil }
        self.date = date
        if let current = source[kIOPSCurrentCapacityKey] as? Int, let max = source[kIOPSMaxCapacityKey] as? Int,
           max > 0, (0...max).contains(current) {
            level = Int((100 * Double(current) / Double(max)).rounded())
        } else { level = nil }
        if source[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue { state = .discharging }
        else if source[kIOPSIsChargingKey] as? Bool == true { state = .charging }
        else if source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue {
            state = source[kIOPSIsChargedKey] as? Bool == true ? .charged : .connected
        } else { state = .unknown }
        let time = source[state == .charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
        minutes = (state == .charging || state == .discharging) ? time.flatMap { (1..<65535).contains($0) ? $0 : nil } : nil
        let cycles = registry["CycleCount"] as? Int ?? profile?.cycles
        health = BatteryHealth(condition: profile?.condition ?? source[kIOPSBatteryHealthKey] as? String,
                               capacity: profile?.capacity, cycles: cycles.flatMap { $0 >= 0 ? $0 : nil })
        let adapter = registry["AdapterDetails"] as? [String: Any]
        adapterWatts = (adapter?[kIOPSPowerAdapterWattsKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let millivolts = registry["Voltage"] as? Int ?? source[kIOPSVoltageKey] as? Int
        voltage = millivolts.flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        // The registry can encode a negative discharge current as an unsigned integer.
        let current = registry["Amperage"] as? NSNumber ?? source[kIOPSCurrentKey] as? NSNumber
        if let voltage, let current { watts = voltage * Double(current.int32Value) / 1000 }
        else { watts = nil }
        let rawTemperature = (registry["Temperature"] as? NSNumber)?.doubleValue
        temperature = rawTemperature.flatMap { (1...10000).contains($0) ? $0 / 100 : nil }
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    static func read(profile: BatteryHealth?) -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in sources {
            guard let source = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return Self(source: source, registry: properties(), profile: profile)
        }
        return nil
    }
    private static func properties() -> [String: Any] {
        var found = registry("AppleSmartBattery")
        // macOS 27 keeps the temperature with the battery pack.
        if found["Temperature"] == nil { found["Temperature"] = (registry("AppleSmartBatteryPack")["BatteryData"] as? [String: Any])?["Temperature"] }
        return found
    }
    private static func registry(_ name: String) -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, nil, 0) == KERN_SUCCESS else { return [:] }
        return properties?.takeRetainedValue() as? [String: Any] ?? [:]
    }
}

struct ChargeLimit {
    let current: Int
    let options: [Int]

    init?(current: Int, options: [Int]) {
        let supported = [80, 85, 90, 95, 100].filter(options.contains)
        guard supported.count > 1, supported.contains(current) else { return nil }
        self.current = current
        self.options = supported
    }
    static func read() -> Self? {
        guard let options = DSChargeOptions() else { return nil }
        return Self(current: DSCurrentChargeLimit(), options: options.map(\.intValue))
    }
    func apply(_ percent: Int, write: (Int) -> Bool = DSSetChargeLimit, read: () -> Int = DSCurrentChargeLimit) async -> Bool {
        guard options.contains(percent), percent != current, write(percent) else { return false }
        // A successful request can precede propagation to the system settings.
        for delay in [0, 150, 400, 800] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            if read() == percent { return true }
        }
        return false
    }
}

struct BatteryPoint: Codable {
    let date: Date
    let level: Int
    let connected: Bool
    var startsSegment: Bool?

    // A power change belongs to the new point, not the interval leading up to it.
    func connection(until next: Self) -> Bool? {
        next.startsSegment != true && (0..<900).contains(next.date.timeIntervalSince(date)) ? connected : nil
    }

    @discardableResult static func record(_ point: Self, in points: inout [Self]) -> Bool {
        let count = points.count
        if let first = points.first, let last = points.last,
           point.date.timeIntervalSince(first.date) > 86400 || last.date > point.date {
            points.removeAll { !(0...86400).contains(point.date.timeIntervalSince($0.date)) }
        }
        if let last = points.last, point.date.timeIntervalSince(last.date) < 240,
           last.connected == point.connected, point.startsSegment != true { return points.count != count }
        if points.last?.date == point.date { points.removeLast() }
        points.append(point)
        if points.count > 500 { points.removeFirst(points.count - 500) }
        return true
    }
}
