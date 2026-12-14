import SwiftUI

struct WidgetComparison {
    typealias Sample = WidgetSeries.Sample
    static let window: TimeInterval = 120
    let end: Date
    let cpu, memory: [Sample]
    let currentCPU, currentMemory: Double?

    init(_ data: WidgetData, now: Date = Date()) {
        end = now
        currentCPU = Self.fraction(data.cpu?.busy)
        cpu = Self.trace(data.cpuHistory.map { Sample($0.date, $0.busy) }, ending: now)
        // Memory history stores bytes. Only the current machine's known capacity gives a percentage.
        guard let live = data.memory, live.total > 0, (0...Self.window).contains(now.timeIntervalSince(live.date)) else {
            memory = []
            currentMemory = nil
            return
        }
        let total = Double(live.total)
        currentMemory = Self.fraction(Double(live.used) / total)
        var points = data.memoryHistory.suffix(1200).compactMap { point -> Sample? in
            guard point.date < live.date, now.timeIntervalSince(point.date) <= Self.window else { return nil }
            return Sample(point.date, Double(point.used) / total)
        }
        points.append(Sample(live.date, Double(live.used) / total))
        memory = Self.trace(points, ending: now)
    }

    private static func fraction(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    private static func trace(_ input: [Sample], ending now: Date) -> [Sample] {
        var result = [Sample]()
        var interrupted = false
        for var point in input where (0...window).contains(now.timeIntervalSince(point.date)) {
            let step = result.last.map { point.date.timeIntervalSince($0.date) }
            if let step, step <= 0 { continue }
            guard fraction(point.value) != nil else { interrupted = true; continue }
            point.restart = interrupted || (step ?? 0) > 45
            result.append(point)
            interrupted = false
        }
        return result
    }

    func position(_ point: Sample) -> Double {
        1 - end.timeIntervalSince(point.date) / Self.window
    }

    func nearest(_ points: [Sample], at fraction: Double) -> Sample? {
        guard (0...1).contains(fraction) else { return nil }
        let date = end.addingTimeInterval((fraction - 1) * Self.window)
        // Allow a one-second hit target for isolated points in the small widget.
        guard let right = points.firstIndex(where: { $0.date >= date }) else {
            guard let last = points.last, date.timeIntervalSince(last.date) <= 1 else { return nil }
            return last
        }
        let next = points[right]
        guard right > 0 else { return next.date.timeIntervalSince(date) <= 1 ? next : nil }
        let previous = points[right - 1]
        let before = date.timeIntervalSince(previous.date), after = next.date.timeIntervalSince(date)
        guard !next.restart || min(before, after) <= 1 else { return nil }
        return before < after ? previous : next
    }
}

extension WidgetFace {
    var comparisonChart: some View {
        ComparisonChart(chart: WidgetComparison(data), p: p, compact: compact)
    }
}

private struct ComparisonChart: View {
    let chart: WidgetComparison
    let p: WidgetPaint
    let compact: Bool
    @HouseState private var cursor: Double?

    var body: some View {
        let cpu = cursor.flatMap { chart.nearest(chart.cpu, at: $0) }
        let memory = cursor.flatMap { chart.nearest(chart.memory, at: $0) }
        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                legend("CPU", cursor == nil ? chart.currentCPU : cpu?.value, dashed: false)
                legend("메모리", cursor == nil ? chart.currentMemory : memory?.value, dashed: true)
            }
            HStack(spacing: 5) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("100%")
                    Spacer()
                    Text("50%")
                    Spacer()
                    Text("0%")
                }.font(.system(size: 9, weight: .medium)).foregroundStyle(p.muted).accessibilityHidden(true)
                GeometryReader { area in
                    plot(cpu: cpu, memory: memory)
                        .contentShape(Rectangle())
                        .onContinuousHover { event in
                            switch event {
                            case .active(let point): cursor = min(1, max(0, (point.x - 3) / max(1, area.size.width - 6)))
                            case .ended: cursor = nil
                            }
                        }
                }
            }
            HStack(spacing: 3) {
                if cursor != nil {
                    time(cpu, dashed: false)
                    Spacer(minLength: 1)
                    time(memory, dashed: true)
                } else if chart.cpu.isEmpty && chart.memory.isEmpty {
                    Text("측정 대기 중")
                } else {
                    Text("2분 전")
                    Spacer(minLength: 1)
                    Text("1분 전")
                    Spacer(minLength: 1)
                    Text("지금")
                }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(p.muted).frame(height: 12)
                .padding(.leading, cursor == nil ? 25 : 0)
        }.padding(compact ? 13 : 16)
    }

    private func line(_ dashed: Bool) -> StrokeStyle {
        StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dashed ? [3, 4] : [])
    }

    private func mark(_ dashed: Bool) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 1, y: 2))
            path.addLine(to: CGPoint(x: 18, y: 2))
        }.stroke(dashed ? p.secondary : p.primary, style: line(dashed))
            .frame(width: 19, height: 4).accessibilityHidden(true)
    }

    private func legend(_ label: String, _ value: Double?, dashed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                mark(dashed)
                Text(label).font(.system(size: 11, weight: .semibold))
            }
            Text(cpuPercent(value)).font(p.number(compact ? 22 : 26)).foregroundStyle(dashed ? p.secondary : p.primary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func time(_ point: WidgetComparison.Sample?, dashed: Bool) -> some View {
        HStack(spacing: 4) {
            mark(dashed)
            Text(point.map { WidgetFace.widgetTime($0.date, seconds: true) } ?? "측정 공백")
        }
    }

    private func plot(cpu: WidgetComparison.Sample?, memory: WidgetComparison.Sample?) -> some View {
        Canvas { context, size in
            let w = max(1, size.width - 6), h = max(1, size.height - 12)
            func position(_ sample: WidgetComparison.Sample) -> CGPoint {
                CGPoint(x: 3 + w * chart.position(sample), y: 6 + h * (1 - sample.value))
            }
            for level in 0...2 {
                let y = 6 + h * CGFloat(level) / 2
                context.fill(Path(CGRect(x: 3, y: y, width: w, height: 0.8)), with: .color(p.ink.opacity(0.17)))
            }
            if let cursor {
                let x = 3 + cursor * w
                context.fill(Path(CGRect(x: x, y: 4, width: 1, height: h + 4)), with: .color(p.ink.opacity(0.4)))
            }
            for dashed in [false, true] {
                let points = dashed ? chart.memory : chart.cpu
                let highlight = cursor == nil ? points.last : (dashed ? memory : cpu)
                let color = dashed ? p.secondary : p.primary
                var path = Path()
                for (index, sample) in points.enumerated() {
                    let dot = position(sample)
                    if index == 0 || sample.restart {
                        path.move(to: dot)
                        if index + 1 == points.count || points[index + 1].restart {
                            context.fill(Path(ellipseIn: CGRect(x: dot.x - 1.5, y: dot.y - 1.5, width: 3, height: 3)),
                                         with: .color(color))
                        }
                    } else { path.addLine(to: dot) }
                }
                context.stroke(path, with: .color(color), style: line(dashed))
                if let highlight {
                    let dot = position(highlight)
                    let marker = Path(ellipseIn: CGRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6))
                    context.fill(marker, with: .color(color))
                    context.stroke(marker, with: .color(p.base), lineWidth: 1)
                }
            }
        }.accessibilityHidden(true)
    }
}
