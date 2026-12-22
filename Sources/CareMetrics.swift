import Foundation

struct SpaceWarning: Codable, Equatable {
    static let choices = [0, 5, 10, 15, 20]
    var percent = 0
    private var alertedCapacity: Int64?
    init(percent: Int = 0) { self.percent = percent }

    mutating func check(_ sample: VolumePoint) -> Bool {
        guard Self.choices.contains(percent), percent > 0, sample.valid else { return false }
        let ratio = Double(sample.free) * 100 / Double(sample.total)
        if alertedCapacity != sample.total || ratio >= Double(percent + 2) { alertedCapacity = nil }
        guard ratio <= Double(percent), alertedCapacity == nil else { return false }
        alertedCapacity = sample.total
        return true
    }
}

extension VolumePoint {
    var valid: Bool { total > 0 && free >= 0 && free <= total }
}

struct SpaceForecast {
    let dailyLoss: Int64
    let days: Int
    let start: Date

    init?(history: [VolumePoint], latest: VolumePoint, threshold: Int, now: Date) {
        guard latest.valid, (1...99).contains(threshold), (0..<4800).contains(now.timeIntervalSince(latest.date)) else { return nil }
        let target = Double(latest.total) * Double(threshold) / 100
        guard Double(latest.free) > target else { return nil }
        var daily = [latest]
        for sample in history.reversed() where sample.date < latest.date {
            guard sample.valid, sample.total == latest.total, latest.date.timeIntervalSince(sample.date) <= 7 * 86400 else { break }
            guard let last = daily.last, sample.date < last.date else { continue }
            guard last.date.timeIntervalSince(sample.date) <= 48 * 3600 else { break }
            if !Calendar.current.isDate(sample.date, inSameDayAs: last.date) { daily.append(sample) }
        }
        guard daily.count >= 4, let oldest = daily.last, latest.date.timeIntervalSince(oldest.date) >= 72 * 3600 else { return nil }
        var losses = [Double]()
        for (new, old) in zip(daily, daily.dropFirst()) {
            let dt = new.date.timeIntervalSince(old.date)
            if (12 * 3600...48 * 3600).contains(dt) { losses.append(Double(old.free - new.free) * 86400 / dt) }
        }
        guard losses.count >= 3, losses.filter({ $0 > 0 }).count * 3 >= losses.count * 2 else { return nil }
        let median = losses.sorted()[(losses.count - 1) / 2]
        let net = Double(oldest.free - latest.free) * 86400 / latest.date.timeIntervalSince(oldest.date)
        let rate = min(median, net)
        guard rate >= 100_000_000, let bytes = Int64(exactly: rate.rounded()) else { return nil }
        let estimate = ceil((Double(latest.free) - target) / rate)
        guard (1...365).contains(estimate) else { return nil }
        dailyLoss = bytes
        days = Int(estimate)
        start = oldest.date
    }
}

// Only daily aggregates are kept beyond the monitors' rolling day.
struct CareDay: Codable, Identifiable, Equatable {
    /// Midnight in the current time zone.
    private(set) var date: Date
    /// The calendar day, such as 20261222. Midnight is another moment after a change of time zone.
    private(set) var day: Int?
    var pressure: MemoryPressure?
    var thermal: Int?
    var loss: Int?
    var batterySeconds: TimeInterval = 0
    var lastBattery: Date?
    var id: Date { date }
    var rate: Double? {
        guard let loss, batterySeconds >= 1800 else { return nil }
        return Double(loss) * 3600 / batterySeconds
    }

    init(date: Date) {
        self.date = date
        day = Self.day(of: date)
    }
    private static func day(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10000 + parts.month! * 100 + parts.day!
    }
    mutating func align() {
        guard let day else { day = Self.day(of: date); return }
        let parts = DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100)
        if let local = Calendar.current.date(from: parts) { date = Calendar.current.startOfDay(for: local) }
    }
}

struct CareWeek: Codable {
    private(set) var days = [CareDay]()

    static func dates(at now: Date) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    mutating func trim(_ now: Date) {
        for i in days.indices { days[i].align() }
        // Flying west can make today yesterday again. Keep the day that has already started.
        guard let oldest = Self.dates(at: now).last, let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))
        else { return }
        days.removeAll { $0.date < oldest || $0.date > tomorrow }
    }

    mutating func observe(date: Date, pressure: MemoryPressure? = nil, thermal: ProcessInfo.ThermalState? = nil,
                          battery: (BatteryPoint, BatteryPoint)? = nil) -> Bool {
        for i in days.indices { days[i].align() }
        let day = Calendar.current.startOfDay(for: date)
        let index = days.firstIndex { $0.date == day }
        var row = index.map { days[$0] } ?? CareDay(date: day)
        if let pressure, pressure != .unknown, pressure.rawValue > (row.pressure?.rawValue ?? 0) { row.pressure = pressure }
        if let thermal { row.thermal = max(thermal.rawValue, row.thermal ?? 0) }
        if let (a,b) = battery, a.date >= day, b.date == date, a.date < b.date, a.connection(until: b) == false,
           !b.connected, a.level >= b.level, b.date > (row.lastBattery ?? .distantPast) {
            row.loss = (row.loss ?? 0) + a.level - b.level
            row.batterySeconds += b.date.timeIntervalSince(a.date)
            row.lastBattery = b.date
        }
        if row == index.map({ days[$0] }) ?? CareDay(date: day) { return false }
        if let index { days[index] = row } else { days.append(row); days.sort { $0.date < $1.date } }
        trim(date)
        return true
    }

    static func change(on day: Date, volumes: [VolumePoint]) -> Int64? {
        guard let bounds = Calendar.current.dateInterval(of: .day, for: day) else { return nil }
        let samples = volumes.filter { $0.date >= bounds.start && $0.date < bounds.end }
        guard samples.count >= 2, let a = samples.first, let b = samples.last, b.date > a.date,
              samples.allSatisfy({ $0.valid && $0.total == a.total }) else { return nil }
        return b.free - a.free
    }
}

struct StartupSession {
    struct Entry: Identifiable {
        let id: MemoryProcess.ID
        let name: String
        let path: String
        let first: Int64
        var latest: Int64
        var peak: Double?
        var busySeconds: TimeInterval = 0
        var previous: Date?

        func loginState(_ items: [LoginEntry]) -> String {
            let matches = items.filter { $0.path == path || $0.executable?.hasPrefix(path + "/Contents/") == true }
            guard !matches.isEmpty else { return "자동 실행 미확인" }
            if matches.contains(where: { $0.state == .enabled }) { return "로그인 항목 켬" }
            return "등록됨 · " + (matches.first?.state.rawValue ?? "설정 미확인")
        }
    }

    let start: Date
    private(set) var elapsed = 0
    private(set) var samples = 0
    private(set) var active = true
    private(set) var interrupted = false
    private var entries = [MemoryProcess.ID: Entry]()
    var rows: [Entry] {
        entries.values.sorted {
            if $0.busySeconds != $1.busySeconds { return $0.busySeconds > $1.busySeconds }
            return ($0.peak ?? -1) > ($1.peak ?? -1)
        }
    }

    init(start: Date) { self.start = start }
    mutating func stop() { active = false; interrupted = true }
    mutating func record(_ groups: [MemoryGroup]?, cpu: [MemoryProcess.ID: Double], at date: Date) {
        let duration = date.timeIntervalSince(start)
        guard active, duration >= 0 else { return }
        guard duration <= 70 else { stop(); return }
        elapsed = min(60, Int(duration))
        if groups != nil { samples += 1 }
        for group in groups ?? [] {
            var item = entries[group.id] ?? Entry(id: group.id, name: group.app.name, path: group.app.url.path,
                                                   first: group.bytes, latest: group.bytes)
            item.latest = group.bytes
            let value = cpu[group.id]
            if let value, value.isFinite, value >= 0, let last = item.previous, date > last,
               date.timeIntervalSince(last) <= 8 {
                item.peak = max(item.peak ?? 0, value)
                if value >= 0.5 { item.busySeconds += min(date, start.addingTimeInterval(60)).timeIntervalSince(last) }
            }
            item.previous = date
            entries[group.id] = item
        }
        if duration >= 60 { active = false }
    }
}
