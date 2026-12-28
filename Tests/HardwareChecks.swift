import Foundation

@MainActor func checkHardware() async throws {
    // Kinds of core
    let mixed = Dictionary(uniqueKeysWithValues: (0..<10).map { ($0, $0 < 6 ? "E" : "P") })
    let named = CoreLayout.groups(clusters: mixed, levels: [("Super", 4), ("Efficiency", 6)], count: 10)
    try expect(named == [CoreGroup(name: "슈퍼", cores: [6, 7, 8, 9]), CoreGroup(name: "효율", cores: [0, 1, 2, 3, 4, 5])],
               "Kinds of core take the name macOS gives them, fastest first")
    let even = Dictionary(uniqueKeysWithValues: (0..<8).map { ($0, $0 < 4 ? "E" : "P") })
    try expect(CoreLayout.groups(clusters: even, levels: [("Performance", 4), ("Efficiency", 4)], count: 8).map(\.name) == ["성능", "효율"],
               "Kinds with the same number of cores are told apart by their cluster")
    let whole = [CoreGroup(name: "", cores: Array(0..<8))]
    try expect(CoreLayout.groups(clusters: [:], levels: [], count: 8) == whole &&
               CoreLayout.groups(clusters: [0: "E", 1: "P"], levels: [], count: 8) == whole &&
               CoreLayout.groups(clusters: Dictionary(uniqueKeysWithValues: (0..<8).map { ($0, "P") }), levels: [("Performance", 8)], count: 8) == whole,
               "One kind of core, or a cluster list with gaps, is shown as one group")
    let unknown = Dictionary(uniqueKeysWithValues: (0..<8).map { ($0, $0 < 4 ? "X" : "Y") })
    try expect(CoreLayout.groups(clusters: unknown, levels: [("Performance", 4), ("Efficiency", 4)], count: 8) == whole &&
               CoreLayout.groups(clusters: [:], levels: [], count: 0).isEmpty,
               "Clusters that cannot be named are not guessed")
    try expect(CoreLayout.groups(clusters: even, levels: [("Super", 4), ("Efficiency", 4)], count: 8).map(\.name) == ["슈퍼", "효율"] &&
               CoreLayout.groups(clusters: even, levels: [], count: 8).map(\.name) == ["성능", "효율"],
               "A cluster letter takes the name macOS has for that kind, and its own only when macOS names none")
    try expect(CoreLayout.groups(clusters: even, levels: [("Super", 4), ("Performance", 4)], count: 8) == whole &&
               CoreLayout.groups(clusters: Dictionary(uniqueKeysWithValues: (0..<12).map { ($0, $0 < 4 ? "E" : "P") }),
                                 levels: [("Super", 4), ("Performance", 4), ("Efficiency", 4)], count: 12)
                   == [CoreGroup(name: "", cores: Array(0..<12))],
               "A letter that fits two kinds, or none that macOS names, is not turned into a name")
    let live = CoreLayout.current
    try expect(live.flatMap(\.cores).sorted() == Array(0..<ProcessInfo.processInfo.processorCount),
               "This Mac's groups hold every logical CPU once")

    // Readings
    func ticks(_ busy: UInt32, _ idle: UInt32) -> CPUTicks { CPUTicks(user: busy, system: 0, idle: idle, nice: 0) }
    func disk(_ drives: [UInt64: (UInt64, UInt64)]) -> DiskCounters {
        DiskCounters(drives: drives.mapValues { .init(read: $0.0, written: $0.1) })
    }
    let first = HardwareCounters(uptime: 100, cores: [ticks(0, 0), ticks(0, 0)], gpu: 0.4, disk: disk([1: (1000, 500), 2: (70, 70)]))
    let alone = HardwareReading(first, since: nil)
    try expect(alone.cores == nil && alone.disk == nil && alone.gpu == 0.4, "Cores and drives wait for a second reading; the GPU does not")
    let second = HardwareCounters(uptime: 102, cores: [ticks(150, 50), ticks(0, 200)], gpu: nil,
                                  disk: disk([1: (5000, 500), 3: (900, 900)]))
    let reading = HardwareReading(second, since: first)
    try expect(reading.cores == [0.75, 0] && reading.gpu == nil, "Each core is compared with itself, and a missing GPU value stays missing")
    try expect(reading.disk == DiskRate(read: 2000, written: 0), "A drive attached or removed between readings adds nothing")
    try expect(reading.average(CoreGroup(name: "", cores: [0, 1])) == 0.375 && reading.average(CoreGroup(name: "", cores: [0, 2])) == nil &&
               alone.average(CoreGroup(name: "", cores: [0])) == nil, "An average needs every core of its group")
    let fewer = HardwareCounters(uptime: 104, cores: [ticks(300, 100)], gpu: 0, disk: disk([1: (10, 500)]))
    let reset = HardwareReading(fewer, since: second)
    try expect(reset.cores == nil && reset.disk == DiskRate(read: 0, written: 0) && reset.gpu == 0,
               "A changed core count or a counter that went back is not compared")
    try expect(HardwareReading(second, since: second).cores == nil && second.disk!.rate(since: first.disk!, seconds: 0) == nil,
               "No rate without elapsed time")
    try expect(GPULoad.utilization(["Device Utilization %": 24, "Tiler Utilization %": 7]) == 0.24 &&
               GPULoad.utilization(["GPU Activity(%)": 100]) == 1 && GPULoad.utilization(["Device Utilization %": 250]) == nil &&
               GPULoad.utilization(["Tiler Utilization %": 7]) == nil, "Read the device share and reject values that are not a percentage")
    try expect(DiskCounters.drive(["Bytes (Read)": 5, "Bytes (Write)": 7], interconnect: "Apple Fabric") == .init(read: 5, written: 7) &&
               DiskCounters.drive(["Bytes (Read)": 5, "Bytes (Write)": 7], interconnect: "Virtual Interface") == nil &&
               DiskCounters.drive(["Bytes (Read)": 5], interconnect: nil) == nil, "Skip disk images and drives without both counters")
    if let cores = CPUTicks.readCores() {
        try expect(cores.count == ProcessInfo.processInfo.processorCount, "One reading per logical CPU")
    }

    // When they are read
    let domain = "DachsHouse.HardwareChecks"
    let preferences = UserDefaults(suiteName: domain)!
    preferences.removePersistentDomain(forName: domain)
    defer { preferences.removePersistentDomain(forName: domain) }
    let monitor = MemoryMonitor(preferences: preferences)
    monitor.display(.widget, visible: true)
    monitor.display(.menu, visible: true)
    monitor.display(.mac, visible: true)
    try expect(!monitor.needsHardware, "Widgets, menus and a hidden window never read cores, graphics or drives")
    monitor.setWindowVisible(true)
    try expect(monitor.needsHardware, "The Mac page reads them while it is on screen")
    monitor.updateHardware(first)
    monitor.updateHardware(HardwareCounters(uptime: 100.2, cores: [ticks(9, 1), ticks(9, 1)], gpu: 1, disk: nil))
    monitor.updateHardware(HardwareCounters(uptime: 99, cores: [ticks(9, 1), ticks(9, 1)], gpu: 1, disk: nil))
    try expect(monitor.hardware?.gpu == 0.4 && monitor.hardware?.cores == nil, "A reading a moment after the last, or older, is ignored")
    monitor.updateHardware(second)
    try expect(monitor.hardware?.cores == [0.75, 0], "The next tick compares with the last one kept")
    monitor.display(.mac, visible: false)
    try expect(!monitor.needsHardware && monitor.hardware == nil, "Leaving the page stops the readings and clears them")
    monitor.display(.diagnosis, visible: true)
    try expect(monitor.needsHardware, "The diagnosis page reads them too")
    monitor.setWindowVisible(false)
    monitor.updateHardware(first)
    monitor.updateHardware(second)
    monitor.setSleeping(true)
    try expect(monitor.hardware == nil, "Sleep clears the readings")
    monitor.setSleeping(false)
    monitor.startDiagnosis()
    try expect(monitor.needsHardware, "A diagnosis reads them with the window closed")
    monitor.cancelDiagnosis()
    try expect(!monitor.needsHardware, "And stops when it is cancelled")
    monitor.display(.widget, visible: false)
    monitor.display(.menu, visible: false)
    monitor.display(.diagnosis, visible: false)

    // 30-second diagnosis
    func point(_ seconds: Double) -> MemoryPoint {
        MemoryPoint(MemoryReading(date: Date(timeIntervalSinceReferenceDate: seconds), total: 8 << 30, pageSize: 4096,
                                  vm: vm_statistics64(), swap: nil, pressure: .normal)!)
    }
    func hardware(gpu: Double?, read: UInt64, written: UInt64) -> HardwareReading {
        HardwareReading(HardwareCounters(uptime: 1, cores: nil, gpu: gpu, disk: disk([1: (read, written)])),
                        since: HardwareCounters(uptime: 0, cores: nil, gpu: nil, disk: disk([1: (0, 0)])))
    }
    var run = DiagnosticRun()
    _ = run.record(point(0), groups: nil, cpu: [:], hardware: hardware(gpu: 0.2, read: 1_000, written: 0), thermal: .nominal)
    _ = run.record(point(10), groups: nil, cpu: [:], hardware: hardware(gpu: 0.87, read: 120_000_000, written: 2_000), thermal: .nominal)
    _ = run.record(point(20), groups: nil, cpu: [:], hardware: nil, thermal: .nominal)
    let report = run.record(point(30), groups: nil, cpu: [:], hardware: hardware(gpu: nil, read: 0, written: 35_000_000), thermal: .nominal)
    try expect(report?.detail.hasSuffix("\nGPU 최고 87%  ·  디스크 최고 읽기 120 MB/s, 쓰기 35 MB/s") == true,
               "A diagnosis keeps the highest graphics and drive activity it saw")
    var plain = DiagnosticRun()
    _ = plain.record(point(0), groups: nil, cpu: [:], thermal: .nominal)
    try expect(plain.record(point(30), groups: nil, cpu: [:], thermal: .nominal)?.detail.contains("GPU") == false,
               "Nothing is said about hardware that was never read")
}
