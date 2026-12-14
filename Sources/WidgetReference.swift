import Foundation

// One observation per five-minute bucket keeps pressure event bursts from biasing the reference.
struct WidgetReference {
    struct Range {
        let median: Double
        let upper: Double

        init?(_ values: [Double]) {
            let sorted = values.filter(\.isFinite).sorted()
            guard sorted.count >= 6 else { return nil }
            let middle = sorted.count / 2
            median = (sorted[(sorted.count - 1) / 2] + sorted[middle]) / 2
            upper = sorted[Int((Double(sorted.count - 1) * 0.9).rounded(.up))]
        }
    }
    let cpu: Range?
    let memory: Range?

    init(day: [MemoryPoint] = [], now: Date = Date()) {
        var cpuByBucket = [Int: Double]()
        var memoryByBucket = [Int: Double]()
        for point in day {
            let elapsed = now.timeIntervalSince(point.date)
            guard (300...86400).contains(elapsed) else { continue }
            let bucket = Int(elapsed / 300)
            // A pressure event can record memory without sampling CPU in the same bucket.
            if let busy = point.cpuBusy, (0...1).contains(busy) { cpuByBucket[bucket] = busy }
            if point.used >= 0 { memoryByBucket[bucket] = Double(point.used) }
        }
        cpu = Range(Array(cpuByBucket.values))
        memory = Range(Array(memoryByBucket.values))
    }

    struct Comparison {
        let baseline: Double
        let label: String
        let high: Bool
    }
}

extension WidgetData {
    func comparison(_ metric: WidgetContent) -> WidgetReference.Comparison? {
        switch metric {
        case .cpu, .summary:
            guard let cpu, let reference = reference.cpu else { return nil }
            let delta = Int(((cpu.busy - reference.median) * 100).rounded())
            let difference = delta == 0 ? "비슷" : (delta > 0 ? "+" : "") + "\(delta)%p"
            let threshold = max(reference.upper, reference.median + 0.20)
            let recent = cpuHistory.suffix(3)
            let high = recent.count == 3 && recent.allSatisfy { $0.busy > threshold } &&
                (recent.last?.date.timeIntervalSince(recent.first?.date ?? .distantPast) ?? 0) <= 90
            return .init(baseline: reference.median, label: "평소 대비 " + difference, high: high)
        case .memory:
            guard let memory, let reference = reference.memory,
                  let typical = Int64(exactly: reference.median.rounded()) else { return nil }
            let delta = memory.used - typical
            return .init(baseline: reference.median, label: "평소 대비 " + memoryChangeText(delta),
                         high: Double(memory.used) > reference.upper && delta >= memory.total / 10)
        default: return nil
        }
    }

    var notice: String? {
        guard mood == .calm else { return nil }
        if comparison(.cpu)?.high == true { return "CPU 평소보다 높음" }
        if comparison(.memory)?.high == true { return "메모리 평소보다 높음" }
        return nil
    }
}
