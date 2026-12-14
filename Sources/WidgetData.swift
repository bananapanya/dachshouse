import Foundation

// A single read of the live monitors. The editor and the panel render the same snapshot.
struct WidgetData {
    let cpu: CPULoad?
    let cpuHistory: [(date: Date, busy: Double)]
    let memory: MemoryReading?
    let memoryHistory: [MemoryPoint]
    let disk: VolumePoint?
    let diskHistory: [VolumePoint]
    let battery: BatteryReading?
    let hasBattery: Bool
    let chargeHistory: [BatteryPoint]
    let network: TransferHistory
    let mood: DachsMood
    var reference = WidgetReference()
    var thermal: ProcessInfo.ThermalState?
    var latest: ActivityRow?
    var week = CareWeek()
    var sustainedCPU = false

    // The mascot shows one priority, but each tile can have its own warning.
    func warning(_ metric: WidgetContent) -> Bool {
        switch metric {
        case .cpu: return sustainedCPU
        case .memory: return memory?.pressure == .warning || memory?.pressure == .critical
        case .disk: return DachsMood.lowSpace(disk)
        case .battery: return DachsMood.lowBattery(battery)
        case .network, .summary: return false
        }
    }

    var storage: VolumePoint? {
        guard let disk, disk.valid else { return nil }
        return disk
    }

    func fraction(_ metric: WidgetContent) -> Double? {
        switch metric {
        case .summary, .cpu: return cpu?.busy
        case .memory: return memory.map { Double($0.used) / Double($0.total) }
        case .disk: return storage.map { Double($0.free) / Double($0.total) }
        case .battery: return battery?.level.map { Double($0) / 100 }
        case .network: return nil
        }
    }

    func value(_ metric: WidgetContent) -> String {
        switch metric {
        case .disk: return DiskMenuValue.free.text(storage)
        case .network: return TransferRate.text(network.rate?.down)
        default: return cpuPercent(fraction(metric))
        }
    }

    var powerStatus: String {
        guard let battery else { return hasBattery ? "잔량 확인 불가" : "내장 배터리 없음" }
        return battery.estimate ?? battery.state.rawValue
    }

    var pressure: String { "압력 " + (memory?.pressure.label ?? "확인 중") }
    var upstream: String { TransferRate.text(network.rate?.up) }
    var memoryCapacity: String {
        guard let memory else { return "측정 대기 중" }
        return memoryText(memory.used) + " / " + memoryText(memory.total)
    }
    func detail(_ metric: WidgetContent) -> String {
        switch metric {
        case .summary: return mood.title
        case .cpu:
            guard let cpu else { return "측정 대기 중" }
            return "사용자 " + cpuPercent(cpu.user) + " · 시스템 " + cpuPercent(cpu.system)
        case .memory: return memoryCapacity
        case .disk: return storage.map { "전체 " + diskText($0.total) } ?? "용량 확인 불가"
        case .battery: return powerStatus
        case .network: return "↑ " + upstream
        }
    }

    func series(_ metric: WidgetContent) -> WidgetSeries {
        typealias Sample = WidgetSeries.Sample
        switch metric {
        case .summary, .cpu:
            return WidgetSeries(.cpu, samples: cpuHistory.map { Sample($0.date, $0.busy) }, gap: 45, window: 120)
        case .memory:
            guard let memory else { return .empty(.memory) }
            let start = memory.date.addingTimeInterval(-900)
            var history = memoryHistory.suffix(1200).compactMap { point -> Sample? in
                guard point.date >= start, point.date < memory.date else { return nil }
                return Sample(point.date, Double(point.used))
            }
            history.append(Sample(memory.date, Double(memory.used)))
            return WidgetSeries(.memory, samples: history, gap: 75, window: 900)
        case .disk:
            guard let storage else { return .empty(.disk) }
            var samples = diskHistory.suffix(1440).compactMap { point -> Sample? in
                guard point.total == storage.total, (0...point.total).contains(point.free),
                      point.date < storage.date else { return nil }
                return Sample(point.date, Double(point.free))
            }
            samples.append(Sample(storage.date, Double(storage.free)))
            return WidgetSeries(.disk, samples: samples, gap: 900, window: 86400)
        case .battery:
            guard let battery, battery.state != .unknown, let level = battery.level else { return .empty(.battery) }
            var samples = chargeHistory.compactMap { point -> Sample? in
                guard (0...100).contains(point.level), point.date <= battery.date else { return nil }
                return Sample(point.date, Double(point.level) / 100, plugged: point.connected, restart: point.startsSegment == true)
            }
            if samples.last?.date != battery.date {
                samples.append(Sample(battery.date, Double(level) / 100, plugged: battery.pluggedIn))
            }
            return WidgetSeries(.battery, samples: samples, gap: 900.0.nextDown, window: 43200)
        case .network:
            guard network.rate != nil else { return .empty(.network) }
            let samples = network.samples.map { Sample($0.date, $0.down, secondary: $0.up, restart: $0.startsSegment) }
            return WidgetSeries(.network, samples: samples, gap: 12, window: 120)
        }
    }
}

struct WidgetSeries {
    struct Sample {
        let date: Date
        let value: Double
        let secondary: Double?
        let plugged: Bool
        var restart: Bool

        init(_ date: Date, _ value: Double, secondary: Double? = nil, plugged: Bool = false, restart: Bool = false) {
            self.date = date
            self.value = value
            self.secondary = secondary
            self.plugged = plugged
            self.restart = restart
        }
    }

    let metric: WidgetContent
    let samples: [Sample]
    let lower: Double
    let upper: Double
    let duration: TimeInterval

    static func empty(_ metric: WidgetContent) -> Self {
        Self(metric, samples: [], gap: 0, window: 0)
    }

    init(_ metric: WidgetContent, samples input: [Sample], gap: TimeInterval, window: TimeInterval) {
        self.metric = metric
        let end = input.last?.date ?? .distantPast
        var filtered = [Sample]()
        for var sample in input where (0...window).contains(end.timeIntervalSince(sample.date)) {
            guard sample.value.isFinite, sample.value >= 0 else { continue }
            if let previous = filtered.last {
                let step = sample.date.timeIntervalSince(previous.date)
                guard step > 0 else { continue }
                if step > gap { sample.restart = true }
            }
            filtered.append(sample)
        }
        samples = filtered
        duration = end.timeIntervalSince(filtered.first?.date ?? end)
        let maxValue = filtered.reduce(0.0) { max($0, $1.value, $1.secondary ?? 0) }
        switch metric {
        case .memory, .disk:
            let minValue = filtered.map(\.value).min() ?? 0
            let margin = max((maxValue - minValue) * 0.12, metric == .memory ? 64 * 1048576 : 100_000_000)
            lower = max(0, minValue - margin)
            upper = maxValue + margin
        case .network:
            lower = 0
            upper = max(1, maxValue)
        default:
            lower = 0
            upper = 1
        }
    }

    func position(_ sample: Sample) -> Double {
        guard let first = samples.first, duration > 0 else { return 1 }
        return sample.date.timeIntervalSince(first.date) / duration
    }

    func fraction(_ value: Double) -> Double {
        min(1, max(0, (value - lower) / (upper - lower)))
    }

    func nearest(_ fraction: Double) -> Sample? {
        guard let first = samples.first, duration > 0 else { return samples.last }
        let date = first.date.addingTimeInterval(duration * min(1, max(0, fraction)))
        guard let right = samples.firstIndex(where: { $0.date >= date }) else { return samples.last }
        let next = samples[right]
        if right == 0 || date == next.date { return next }
        if next.restart { return nil }
        let previous = samples[right - 1]
        return date.timeIntervalSince(previous.date) < next.date.timeIntervalSince(date) ? previous : next
    }

    func text(_ value: Double) -> String {
        switch metric {
        case .memory: return memoryText(Self.bytes(value))
        case .disk: return diskText(Self.bytes(value))
        case .network: return TransferRate.text(value)
        default: return cpuPercent(value)
        }
    }

    private static func bytes(_ value: Double) -> Int64 {
        guard value.isFinite else { return 0 }
        if value >= Double(Int64.max) { return Int64.max }
        return value <= -Double(Int64.max) ? -Int64.max : Int64(value)
    }

    var span: String {
        if duration < 1 { return "측정 대기 중" }
        if duration < 60 { return "최근 \(Int(duration))초" }
        if duration < 3600 {
            let seconds = Int(duration) % 60
            return "최근 \(Int(duration / 60))분" + (duration < 180 && seconds > 0 ? " \(seconds)초" : "")
        }
        let hours = Int(duration / 3600)
        let minutes = Int(duration / 60) % 60
        return "최근 \(hours)시간" + (minutes > 0 ? " \(minutes)분" : "")
    }

    var change: String? {
        guard let first = samples.first, let last = samples.last, duration > 0 else { return nil }
        let delta = last.value - first.value
        switch metric {
        case .disk: return changeText(Self.bytes(delta))
        case .memory: return memoryChangeText(Self.bytes(delta))
        case .network: return "최고 ↓ " + TransferRate.text(samples.map(\.value).max())
        default:
            let diff = Int((delta * 100).rounded())
            return diff == 0 ? "변화 없음" : (diff > 0 ? "+" : "") + "\(diff)%p"
        }
    }
}
