import SwiftUI

/// Time series with a fixed or peak-relative scale. Gaps longer than `gap` and `breaks` split the line.
struct TrendLine: View {
    let points: [(Date, Double)]
    let color: Color
    let duration: Double
    let gap: Double
    var floor: Double = 1
    var breaks = Set<Date>()
    var guides = false
    var dots = true

    static func cpu(_ samples: [AppCPU.Point], interval: Int) -> Self {
        Self(points: samples.map { ($0.date, $0.fraction) }, color: Ink.colors[2], duration: 300,
             gap: Double(interval) * 2.5, breaks: Set(samples.filter(\.startsSegment).map(\.date)))
    }

    var body: some View {
        Canvas { context, size in
            if guides {
                for fraction in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    let y = 3 + (size.height - 6) * fraction
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.secondary.opacity(0.22)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 4]))
                }
            }
            guard let end = points.last?.0 else { return }
            let peak = max(floor, points.map(\.1).max() ?? 0)
            let span = max(1, min(duration, end.timeIntervalSince(points[0].0)))
            var segments = [[CGPoint]](), last: Date?
            for (date, value) in points {
                let position = CGPoint(x: 3 + (size.width - 6) * (1 - end.timeIntervalSince(date) / span),
                                       y: 3 + (size.height - 6) * (1 - min(value, peak) / peak))
                if let last, date.timeIntervalSince(last) <= gap && !breaks.contains(date) { segments[segments.count - 1].append(position) }
                else { segments.append([position]) }
                last = date
            }
            let shade = Gradient(colors: [color.opacity(0.26), color.opacity(0.02)])
            for segment in segments {
                guard let first = segment.first, let tail = segment.last else { continue }
                var line = Path()
                line.addLines(segment)
                if segment.count > 1 {
                    var area = line
                    area.addLine(to: CGPoint(x: tail.x, y: size.height - 3))
                    area.addLine(to: CGPoint(x: first.x, y: size.height - 3))
                    area.closeSubpath()
                    context.fill(area, with: .linearGradient(shade, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    context.stroke(line, with: .color(color), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if dots || segment.count == 1 {
                    for point in (dots ? segment : [first]) {
                        context.fill(Path(ellipseIn: CGRect(x: point.x - 1.6, y: point.y - 1.6, width: 3.2, height: 3.2)), with: .color(color))
                    }
                }
            }
            if let tail = segments.last?.last {
                context.fill(Path(ellipseIn: CGRect(x: tail.x - 3, y: tail.y - 3, width: 6, height: 6)), with: .color(color))
            }
        }.background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
    }
}

/// Small auto-scaled line for summary tiles. Shows the shape of a change, not exact values.
struct Sparkline: View {
    let points: [(Date, Double)]
    let color: Color
    var range: ClosedRange<Double>? = nil

    var body: some View {
        Canvas { context, size in
            guard points.count > 1, let start = points.first?.0, let end = points.last?.0 else { return }
            let values = points.map(\.1)
            var low = range?.lowerBound ?? values.min() ?? 0
            var high = range?.upperBound ?? values.max() ?? 1
            if high - low <= .ulpOfOne {
                let pad = max(abs(high) * 0.05, 1)
                low -= pad
                high += pad
            }
            let span = max(1, end.timeIntervalSince(start))
            let line = points.map { date, value in
                CGPoint(x: 2 + (size.width - 6) * date.timeIntervalSince(start) / span,
                        y: 3 + (size.height - 6) * (1 - (min(max(value, low), high) - low) / (high - low)))
            }
            var path = Path()
            path.addLines(line)
            var area = path
            area.addLine(to: CGPoint(x: line[line.count - 1].x, y: size.height))
            area.addLine(to: CGPoint(x: line[0].x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.3), color.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(path, with: .color(color), style: .init(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            let tail = line[line.count - 1]
            context.fill(Path(ellipseIn: CGRect(x: tail.x - 2.6, y: tail.y - 2.6, width: 5.2, height: 5.2)), with: .color(color))
        }.accessibilityHidden(true)
    }
}

/// Up or down change next to a sparkline. `warnsWhenUp` picks which direction is worth noticing; nil keeps it neutral.
struct ChangeBadge: View {
    let text: String
    let rising: Bool?
    var warnsWhenUp: Bool? = true
    var body: some View {
        let warn = rising.flatMap { rising in warnsWhenUp.map { rising == $0 } } ?? false
        HStack(spacing: 2) {
            if let rising { Image(systemName: rising ? "arrow.up.right" : "arrow.down.right").imageScale(.small) }
            Text(text)
        }.font(.caption2.weight(.semibold).monospacedDigit()).lineLimit(1)
            .foregroundStyle(warn ? Ink.clay : .secondary)
    }
}
