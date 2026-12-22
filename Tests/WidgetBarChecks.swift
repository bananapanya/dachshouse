import Foundation

@MainActor func checkWidgetBars() throws {
    typealias Point = WidgetSeries.Sample
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func time(_ second: Int) -> Date { start.addingTimeInterval(Double(second)) }
    let dense = (0...120).map { i in
        Point(time(i), i == 1 ? 0.95 : i == 2 ? 0 : 0.3, plugged: i == 2)
    }
    for compact in [true, false] {
        func bars(_ metric: WidgetContent, _ points: [Point]) -> WidgetBarSamples {
            WidgetBarSamples(WidgetSeries(metric, samples: points, gap: 12, window: 120), compact: compact)
        }
        let cpu = bars(.cpu, dense)
        try expect(cpu.slots.count == (compact ? 20 : 36) && cpu.slots[0]?.date == time(1) &&
                   cpu.slots[cpu.slots.count - 1]?.date == time(120),
                   "Time buckets retain brief CPU peaks and reserve the final column for the current reading")
        try expect(bars(.memory, dense).slots[0]?.value == 0.95 &&
                   bars(.battery, dense).slots.compactMap { $0 }.contains { $0.value == 0 && $0.plugged } &&
                   bars(.disk, dense).slots.compactMap { $0 }.contains { $0.value == 0 },
                   "Memory keeps peaks while disk and battery retain measured lows, including zero")
        var transfer = dense
        transfer[0] = Point(time(0), 5, secondary: 1)
        transfer[1] = Point(time(1), 2, secondary: 9)
        let pair = bars(.network, transfer).slots[0]
        try expect(pair?.value == 2 && pair?.secondary == 9 && pair?.date == time(1),
                   "Download and upload readings must refer to the same instant")
        let gap = bars(.cpu, [Point(time(0), 0.1), Point(time(5), 0.2), Point(time(95), 0.3), Point(time(100), 0.4)])
        try expect(gap.slots[gap.index(at: 0.5)!] == nil && gap.index(at: 0) == 0 &&
                   gap.index(at: 1) == gap.slots.count - 1 && gap.index(at: .nan) == nil,
                   "Hovering in a gap does not select a measurement across the interruption")
        // One minute at 2 seconds, then one at 5: fewer readings than columns, but no interruption.
        let quick = stride(from: 0, through: 60, by: 2).map { Point(time($0), 0.3) }
        let slow = stride(from: 65, through: 120, by: 5).map { Point(time($0), 0.6) }
        let mixed = bars(.cpu, quick + slow)
        try expect(mixed.slots.allSatisfy { $0 != nil } && mixed.slots[mixed.slots.count - 2]?.value == 0.6 &&
                   mixed.slots[1]?.value == 0.3, "Slower measuring does not look like missing records")
        try expect(bars(.battery, []).index(at: 0) == nil && bars(.memory, [dense[0]]).slots.count == 1,
                   "Missing and single readings do not generate extra bars")
    }
}
