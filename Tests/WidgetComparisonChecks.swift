import AppKit

@MainActor func checkWidgetComparison() throws {
    let now = Date(timeIntervalSinceReferenceDate: 1_000)
    func at(_ seconds: Int) -> Date { now.addingTimeInterval(Double(seconds)) }
    func memory(_ seconds: Int, _ pages: UInt32, total: Int64 = 100) -> MemoryReading {
        var vm = vm_statistics64()
        vm.internal_page_count = pages
        return MemoryReading(date: at(seconds), total: total * 4096, pageSize: 4096, vm: vm,
                             swap: nil, pressure: .normal)!
    }
    func chart(_ cpu: [(Date, Double)], _ history: [MemoryReading], live: MemoryReading?,
               load: CPULoad? = nil) -> WidgetComparison {
        let data = WidgetData(cpu: load, cpuHistory: cpu, memory: live, memoryHistory: history.map { MemoryPoint($0) },
                              disk: nil, diskHistory: [], battery: nil, hasBattery: false, chargeHistory: [],
                              network: TransferHistory(), mood: .waiting)
        return WidgetComparison(data, now: now)
    }

    let trace = chart([(at(-121), 1), (at(-120), 0), (at(-80), 0.5), (at(-10), 0.25), (at(-5), 0.4)],
                      [memory(-90, 45), memory(-60, 70), memory(-30, 100), memory(0, 65)],
                      live: memory(0, 60), load: CPULoad(user: 0.25, system: 0.15))
    try expect(trace.cpu.map(\.value) == [0, 0.5, 0.25, 0.4] && trace.memory.map(\.value) == [0.45, 0.7, 1, 0.6] &&
               trace.currentCPU == 0.4 && trace.currentMemory == 0.6,
               "Compare percentages on a fixed scale and replace the duplicate live reading")
    try expect(trace.position(trace.cpu[0]) == 0 && trace.position(trace.memory[0]) == 0.25 &&
               trace.position(trace.memory[3]) == 1 && trace.position(trace.cpu[3]) < 1,
               "Keep both traces on the same two-minute axis without stretching shorter histories")
    try expect(trace.cpu[2].restart && trace.nearest(trace.cpu, at: 0.5) == nil &&
               trace.nearest(trace.memory, at: 0.5)?.value == 0.7 &&
               trace.nearest(trace.cpu, at: 0.25)?.date == at(-80) && trace.nearest(trace.memory, at: 0.25)?.date == at(-90),
               "Hover reads independent sample times without interpolating or bridging a gap")

    let invalid = chart([(at(-20), 0.5), (at(-15), .nan), (at(-10), 0.4), (at(-10), 1), (at(-12), 1),
                         (at(-5), -0.1), (at(0), 1.2), (at(1), 0)],
                        [memory(-10, 30), memory(-5, 120, total: 200)], live: memory(0, 40),
                        load: CPULoad(user: .infinity, system: 0))
    try expect(invalid.cpu.count == 2 && invalid.cpu[1].restart && invalid.currentCPU == nil &&
               invalid.memory.count == 2 && invalid.memory[1].restart && invalid.nearest(invalid.cpu, at: 0.875) == nil,
               "Invalid percentages break the trace and duplicate, reversed or future samples are discarded")
    let absent = chart([], [memory(-30, 10)], live: nil)
    try expect(absent.memory.isEmpty && absent.currentMemory == nil && absent.currentCPU == nil &&
               absent.nearest(absent.cpu, at: 1) == nil, "No inferred memory capacity or fabricated CPU reading")
    let single = chart([(at(-60), 0.5)], [], live: memory(-121, 45))
    try expect(single.memory.isEmpty && single.nearest(single.cpu, at: 0.5)?.value == 0.5 &&
               single.nearest(single.cpu, at: 1) == nil, "An isolated point stays at its own timestamp")
}
