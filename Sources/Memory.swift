import Foundation
import Darwin

// RAM is sold in binary multiples. Use the same units for the total and its parts.
func memoryText(_ bytes: Int64?) -> String {
    guard let bytes else { return "—" }
    return bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
}

func memoryChangeText(_ bytes: Int64) -> String {
    bytes == 0 ? "변화 없음" : (bytes < 0 ? "−" : "+") + memoryText(abs(bytes))
}

enum MemoryPressure: Int32, Codable {
    case unknown = 0, normal = 1, warning = 2, critical = 4

    var label: String {
        switch self {
        case .normal: return "정상"
        case .warning: return "주의"
        case .critical: return "위험"
        case .unknown: return "확인 불가"
        }
    }
    var advice: String? {
        switch self {
        case .normal: return nil
        case .warning: return "쓰지 않는 앱이나 브라우저 탭을 닫아 보세요."
        case .critical: return "작업을 저장하고 사용량이 큰 앱부터 확인하세요."
        case .unknown: return "활성 상태 보기에서 메모리 압력을 확인하세요."
        }
    }
}

private func systemValue<T>(_ name: String, initial: T) -> T? {
    var value = initial
    var length = MemoryLayout<T>.size
    let status = withUnsafeMutableBytes(of: &value) {
        sysctlbyname(name, $0.baseAddress, &length, nil, 0)
    }
    return status == 0 && length == MemoryLayout<T>.size ? value : nil
}

struct CPUTicks {
    let user, system, idle, nice: UInt32

    func load(since previous: Self) -> CPULoad? {
        let userTime = Double(user &- previous.user) + Double(nice &- previous.nice)
        let systemTime = Double(system &- previous.system)
        let total = userTime + systemTime + Double(idle &- previous.idle)
        guard total > 0 else { return nil }
        return CPULoad(user: userTime / total, system: systemTime / total)
    }

    static func read() -> Self? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return Self(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }
}

struct CPULoad {
    let user, system: Double
    var busy: Double { user + system }

    static let chip: String? = {
        var length = 0
        let key = "machdep.cpu.brand_string"
        guard sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length + 1)
        guard sysctlbyname(key, &buffer, &length, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }()
}

struct MemoryReading {
    let date: Date
    let total, app, wired, compressed, cached, free: Int64
    let swapUsed, swapTotal: Int64?
    let pressure: MemoryPressure
    let swapIns, swapOuts: UInt64
    var used: Int64 { app + wired + compressed }
    var available: Int64 { total - used }
    var percent: Int { Int((Double(used) / Double(total) * 100).rounded()) }
    var usedText: String { memoryText(used) + " · \(percent)%" }

    init?(date: Date = Date(), total: Int64, pageSize: Int64, vm: vm_statistics64,
          swap: xsw_usage?, pressure: MemoryPressure) {
        guard total > 0, pageSize > 0, pageSize <= 65536 else { return nil }
        self.date = date
        self.total = total
        self.pressure = pressure
        // Purgeable pages are already included in anonymous memory. Speculative pages also count as free.
        let purgeable = Int64(vm.purgeable_count) * pageSize
        app = max(0, Int64(vm.internal_page_count) * pageSize - purgeable)
        wired = Int64(vm.wire_count) * pageSize
        compressed = Int64(vm.compressor_page_count) * pageSize
        let remaining = total - app - wired - compressed
        guard remaining >= 0 else { return nil }
        cached = min(remaining, Int64(vm.external_page_count) * pageSize + purgeable)
        free = max(0, Int64(vm.free_count) - Int64(vm.speculative_count)) * pageSize
        swapUsed = swap.flatMap { Int64(exactly: $0.xsu_used) }
        swapTotal = swap.flatMap { Int64(exactly: $0.xsu_total) }
        swapIns = vm.swapins
        swapOuts = vm.swapouts
    }

    static func read() -> Self? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS,
              let offset = MemoryLayout<vm_statistics64>.offset(of: \.internal_page_count),
              Int(count) * MemoryLayout<integer_t>.size >= offset + MemoryLayout<natural_t>.size else { return nil }
        let level = systemValue("kern.memorystatus_vm_pressure_level", initial: Int32(0))
        return Self(total: Int64(ProcessInfo.processInfo.physicalMemory), pageSize: Int64(vm_page_size), vm: vm,
                    swap: systemValue("vm.swapusage", initial: xsw_usage()),
                    pressure: level.flatMap(MemoryPressure.init(rawValue:)) ?? .unknown)
    }
}

struct MemoryPoint: Codable {
    let date: Date
    let used, compressed: Int64
    let swap: Int64?
    let pressure: MemoryPressure
    let cpuBusy: Double?

    init(_ sample: MemoryReading, cpuBusy: Double? = nil) {
        self.cpuBusy = cpuBusy
        date = sample.date
        used = sample.used
        compressed = sample.compressed
        swap = sample.swapUsed
        pressure = sample.pressure
    }
}

struct MemoryHistory {
    private(set) var day: [MemoryPoint]
    private(set) var recent = [MemoryPoint]()

    init(saved: [MemoryPoint] = [], now: Date = Date()) {
        day = saved.filter { (-86400...0).contains($0.date.timeIntervalSince(now)) && $0.used >= 0 &&
            $0.compressed >= 0 && $0.compressed <= $0.used && ($0.swap ?? 0) >= 0 }
            .sorted { $0.date < $1.date }
        compactDayIfNeeded()
    }

    // Even under sustained oscillation, retain the whole day and each five-minute peak and recovery.
    private mutating func compactDayIfNeeded() {
        guard day.count > 1200 else { return }
        let buckets = Dictionary(grouping: day) { Int($0.date.timeIntervalSinceReferenceDate / 300) }
        day = buckets.keys.sorted().flatMap { key -> [MemoryPoint] in
            guard let points = buckets[key], let first = points.first, let last = points.last,
                  let peak = points.max(by: { $0.pressure.rawValue < $1.pressure.rawValue }) else { return [] }
            var kept = [first]
            if peak.date != first.date { kept.append(peak) }
            if let recovery = points.first(where: { $0.date > peak.date && $0.pressure == .normal }) {
                kept.append(recovery)
            }
            if last.date != kept.last?.date { kept.append(last) }
            return kept
        }
    }

    // Persist a sparse series and keep high-frequency readings only in memory.
    mutating func record(_ point: MemoryPoint) -> Bool {
        recent.removeAll { !(0...3600).contains(point.date.timeIntervalSince($0.date)) }
        if let last = recent.last, last.pressure == point.pressure, point.date.timeIntervalSince(last.date) < 1 { recent.removeLast() }
        recent.append(point)
        day.removeAll { !(0...86400).contains(point.date.timeIntervalSince($0.date)) }
        if let last = day.last, point.date.timeIntervalSince(last.date) < 270,
           last.pressure == point.pressure { return false }
        day.append(point)
        compactDayIfNeeded()
        return true
    }

    func points(seconds: TimeInterval, now: Date) -> [MemoryPoint] {
        let start = now.addingTimeInterval(-seconds)
        let series: [MemoryPoint]
        if seconds <= 3600, let first = recent.first {
            series = day.filter { $0.date < first.date } + recent
        } else { series = day }
        var result = series.filter { $0.date >= start && $0.date <= now }
        if let last = recent.last, last.date >= start, last.date > (result.last?.date ?? .distantPast), last.date <= now { result.append(last) }
        return result
    }

    static func csv(_ points: [MemoryPoint]) -> Data {
        var text = "\u{feff}측정 시각(UTC),사용 중(바이트),압축됨(바이트),스왑 사용(바이트),메모리 압력\r\n"
        for point in points {
            let swap = point.swap.map(String.init) ?? ""
            text += "\(point.date.formatted(.iso8601)),\(point.used),\(point.compressed),\(swap),\(point.pressure.label)\r\n"
        }
        return Data(text.utf8)
    }
}
