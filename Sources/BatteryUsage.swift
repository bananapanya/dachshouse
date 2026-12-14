import Foundation

struct BatteryUsage {
    struct Window {
        let start: BatteryPoint
        let end: BatteryPoint
        var duration: TimeInterval { end.date.timeIntervalSince(start.date) }
        var rate: Double { Double(start.level - end.level) * 3600 / duration }
    }

    let latest: Window?
    let typical: Double?
    let comparisonCount: Int
    let sleep: HouseEvent?

    init(points: [BatteryPoint], events: [HouseEvent], now: Date) {
        let rests = events.filter { event in
            event.kind == .sleep && (0...86400).contains(now.timeIntervalSince(event.date))
        }.sorted { $0.date < $1.date }
        sleep = rests.last

        // Walk backwards so the latest window ends at the last usable observation.
        // Adjacent windows can share a boundary, never a measured interval.
        var windows = [Window]()
        var end: BatteryPoint?
        var next: BatteryPoint?
        var rest = rests.count
        for point in points.reversed() {
            guard (0...86400).contains(now.timeIntervalSince(point.date)), !point.connected,
                  (0...100).contains(point.level) else {
                end = nil
                next = nil
                continue
            }
            defer { next = point }
            guard let next, point.date < next.date, point.connection(until: next) == false,
                  point.level >= next.level else {
                end = point
                continue
            }
            // Older histories predate explicit segment markers.
            while rest > 0 && (rests[rest - 1].start ?? rests[rest - 1].date) >= next.date { rest -= 1 }
            if rest > 0 && rests[rest - 1].date > point.date {
                end = point
                continue
            }
            if let finish = end, finish.date.timeIntervalSince(point.date) >= 1800 {
                windows.append(Window(start: point, end: finish))
                end = point
            }
        }

        latest = windows.first
        let prior = windows.dropFirst().map(\.rate).sorted()
        comparisonCount = prior.count
        typical = prior.count >= 3 ? (prior[(prior.count - 1) / 2] + prior[prior.count / 2]) / 2 : nil
    }
}
