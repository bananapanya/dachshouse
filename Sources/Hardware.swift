import Foundation
import IOKit

/// Logical CPUs of one kind, such as performance or efficiency cores.
struct CoreGroup: Equatable {
    /// Empty when the Mac has one kind of core.
    let name: String
    /// Positions in the per-core readings.
    let cores: [Int]
}

enum CoreLayout {
    static let current = groups(clusters: clusterTypes(), levels: performanceLevels(),
                                count: ProcessInfo.processInfo.processorCount)

    /// `clusters` maps a logical CPU to the letter its cluster has in the device tree. `levels` are the kinds
    /// of core macOS names, fastest first. The two do not refer to each other, so a kind is matched by how many
    /// cores it has, and by the letter when that count is shared.
    static func groups(clusters: [Int: String], levels: [(name: String, count: Int)], count: Int) -> [CoreGroup] {
        guard count > 0 else { return [] }
        let all = [CoreGroup(name: "", cores: Array(0..<count))]
        guard Set(clusters.keys) == Set(0..<count), Set(clusters.values).count > 1 else { return all }
        var rows = [(order: Int, group: CoreGroup)]()
        for (letter, members) in Dictionary(grouping: clusters.keys.sorted(), by: { clusters[$0] ?? "" }) {
            let matches = levels.indices.filter { levels[$0].count == members.count }
            let known = ["E": "Efficiency", "P": "Performance"]
            if matches.count == 1 {
                rows.append((matches[0], CoreGroup(name: title(levels[matches[0]].name), cores: members)))
            } else if let name = known[letter] {
                // The letter only picks one of the kinds that macOS names. "E" is the efficiency cores, and "P" every faster
                // kind: performance cores on one chip, super cores on another. With two faster kinds it says nothing.
                let open = matches.isEmpty ? Array(levels.indices) : matches
                let fits = open.filter { (levels[$0].name == known["E"]) == (letter == "E") }
                if fits.count == 1 {
                    rows.append((fits[0], CoreGroup(name: title(levels[fits[0]].name), cores: members)))
                } else if levels.isEmpty {
                    rows.append((letter == "E" ? 1 : 0, CoreGroup(name: title(name), cores: members)))
                } else { return all }
            } else { return all }
        }
        guard Set(rows.map(\.group.name)).count == rows.count else { return all }
        return rows.sorted { ($0.order, $0.group.cores[0]) < ($1.order, $1.group.cores[0]) }.map(\.group)
    }

    static func title(_ level: String) -> String {
        ["Performance": "성능", "Efficiency": "효율", "Super": "슈퍼"][level] ?? level
    }

    private static func performanceLevels() -> [(name: String, count: Int)] {
        var levels = [(String, Int)]()
        for index in 0..<8 {
            var count: Int32 = 0
            var size = MemoryLayout<Int32>.size
            guard sysctlbyname("hw.perflevel\(index).logicalcpu", &count, &size, nil, 0) == 0, count > 0 else { break }
            var length = 0
            let key = "hw.perflevel\(index).name"
            var name = ""
            if sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 {
                var buffer = [CChar](repeating: 0, count: length + 1)
                if sysctlbyname(key, &buffer, &length, nil, 0) == 0 { name = String(cString: buffer) }
            }
            levels.append((name, Int(count)))
        }
        return levels
    }

    /// Apple silicon only. An Intel Mac has no such entries and shows its cores as one group.
    private static func clusterTypes() -> [Int: String] {
        let parent = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard parent != 0 else { return [:] }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result = [Int: String]()
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let index = (value("logical-cpu-id") as? NSNumber)?.intValue,
                  let letters = value("cluster-type") as? Data else { continue }
            let letter = String(decoding: letters.prefix { $0 != 0 }, as: UTF8.self)
            if !letter.isEmpty { result[index] = letter }
        }
        return result
    }
}

extension CPUTicks {
    /// One entry per logical CPU, in the order macOS numbers them.
    static func readCores() -> [CPUTicks]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        guard count > 0, Int(size) >= Int(count) * states else { return nil }
        return (0..<Int(count)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * states + Int(state)]) }
            return CPUTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM),
                            idle: ticks(CPU_STATE_IDLE), nice: ticks(CPU_STATE_NICE))
        }
    }
}

enum GPULoad {
    /// The share of time the busiest graphics processor was working, as its driver reports it.
    static func read() -> Double? {
        var busiest: Double?
        eachService("IOAccelerator") { service in
            guard let statistics = property(service, "PerformanceStatistics") as? [String: Any],
                  let value = utilization(statistics) else { return }
            busiest = max(busiest ?? 0, value)
        }
        return busiest
    }

    /// Apple and AMD drivers use the first name, some Intel ones the second.
    static func utilization(_ statistics: [String: Any]) -> Double? {
        for key in ["Device Utilization %", "GPU Activity(%)"] {
            guard let value = (statistics[key] as? NSNumber)?.doubleValue else { continue }
            return (0...100).contains(value) ? value / 100 : nil
        }
        return nil
    }
}

/// Bytes each physical drive has read and written since it was attached.
struct DiskCounters: Equatable {
    struct Drive: Equatable { let read, written: UInt64 }
    let drives: [UInt64: Drive]

    static func read() -> Self? {
        var drives = [UInt64: Drive]()
        var found = false
        eachService("IOBlockStorageDriver") { service in
            found = true
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let statistics = property(service, "Statistics") as? [String: Any],
                  let drive = drive(statistics, interconnect: interconnect(service)) else { return }
            drives[id] = drive
        }
        return found ? Self(drives: drives) : nil
    }

    /// A disk image passes its reads on to the drive that holds it, which would count them twice.
    static func drive(_ statistics: [String: Any], interconnect: String?) -> Drive? {
        guard interconnect != "Virtual Interface",
              let read = (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value,
              let written = (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value else { return nil }
        return Drive(read: read, written: written)
    }

    private static func interconnect(_ service: io_service_t) -> String? {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let traits = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Protocol Characteristics" as CFString,
                                                     kCFAllocatorDefault, options) as? [String: Any]
        return traits?["Physical Interconnect"] as? String
    }

    /// Bytes per second over drives present at both readings. One that was attached or removed in between is left out.
    func rate(since previous: Self, seconds: TimeInterval) -> DiskRate? {
        guard seconds > 0 else { return nil }
        var read: UInt64 = 0, written: UInt64 = 0
        for (id, now) in drives {
            guard let before = previous.drives[id], now.read >= before.read, now.written >= before.written else { continue }
            read += now.read - before.read
            written += now.written - before.written
        }
        return DiskRate(read: Double(read) / seconds, written: Double(written) / seconds)
    }
}

struct DiskRate: Equatable {
    let read, written: Double
}

private func eachService(_ name: String, _ body: (io_service_t) -> Void) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
        body(service)
        IOObjectRelease(service)
    }
}

private func property(_ service: io_service_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

/// Counters read together. Two of them make a reading.
struct HardwareCounters {
    let uptime: TimeInterval
    var cores: [CPUTicks]?
    var gpu: Double?
    var disk: DiskCounters?

    static func read() -> Self {
        Self(uptime: ProcessInfo.processInfo.systemUptime, cores: CPUTicks.readCores(), gpu: GPULoad.read(), disk: DiskCounters.read())
    }
}

/// Per-core CPU, graphics and drive activity. Read only while a screen shows them, and never stored.
struct HardwareReading {
    let date: Date
    /// The busy share of each logical CPU, or nil until there are two readings to compare.
    let cores: [Double]?
    let gpu: Double?
    let disk: DiskRate?

    init(_ now: HardwareCounters, since previous: HardwareCounters?, date: Date = Date()) {
        self.date = date
        gpu = now.gpu
        let seconds = previous.map { now.uptime - $0.uptime } ?? 0
        if let before = previous?.cores, let after = now.cores, before.count == after.count, seconds > 0 {
            cores = zip(after, before).map { $0.load(since: $1)?.busy ?? 0 }
        } else { cores = nil }
        if let before = previous?.disk, let after = now.disk { disk = after.rate(since: before, seconds: seconds) }
        else { disk = nil }
    }

    func average(_ group: CoreGroup) -> Double? {
        guard let cores, !group.cores.isEmpty, group.cores.allSatisfy(cores.indices.contains) else { return nil }
        return group.cores.reduce(0) { $0 + cores[$1] } / Double(group.cores.count)
    }
}
