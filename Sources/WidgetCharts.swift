import SwiftUI

struct WidgetPlot: View {
    let series: WidgetSeries
    let paint: WidgetPaint
    var cursor: Double?
    var tiny = false
    var baseline: Double?

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = tiny ? 2 : 4
            let width = max(1, size.width - 2 * inset), height = max(1, size.height - 2 * inset)
            let colors = [paint.primary, paint.secondary]
            let peak = series.samples.last
            let dual = series.metric == .network
            let mid = size.height / 2
            func x(_ sample: WidgetSeries.Sample) -> CGFloat { inset + series.position(sample) * width }
            func point(_ sample: WidgetSeries.Sample, _ secondary: Bool) -> CGPoint {
                let ratio = series.fraction(secondary ? sample.secondary ?? 0 : sample.value)
                let y = dual ? mid + (secondary ? 1 : -1) * ratio * height / 2 : inset + (1 - ratio) * height
                return CGPoint(x: x(sample), y: y)
            }
            if !tiny {
                for i in 0...4 {
                    var line = Path()
                    let y = inset + CGFloat(i) * height / 4
                    line.move(to: CGPoint(x: inset, y: y))
                    line.addLine(to: CGPoint(x: width + inset, y: y))
                    context.stroke(line, with: .color(paint.ink.opacity(dual && i == 2 ? 0.35 : 0.15)),
                                   style: StrokeStyle(lineWidth: 0.7, dash: i == 2 && dual ? [] : [2, 3]))
                }
            }
            if series.metric == .battery {
                for (a, b) in zip(series.samples, series.samples.dropFirst()) where !b.restart && a.plugged {
                    context.fill(Path(CGRect(x: x(a), y: inset, width: x(b)-x(a), height: height)),
                                 with: .color(paint.secondary.opacity(0.19)))
                }
            }
            // A narrow memory chart may not contain the usual level. Keep its scale
            // and show the reference as text only in that case.
            if let baseline, (series.lower...series.upper).contains(baseline) {
                let y = inset + (1 - series.fraction(baseline)) * height
                var marker = Path()
                marker.move(to: CGPoint(x: inset, y: y))
                marker.addLine(to: CGPoint(x: inset + width, y: y))
                context.stroke(marker, with: .color(paint.secondary),
                               style: StrokeStyle(lineWidth: 1.35, dash: [5, 3]))
            }
            for index in 0..<(dual ? 2 : 1) {
                let color = colors[index]
                var path = Path()
                var start: CGPoint?
                var end: CGPoint?
                func finish() {
                    guard let start, let end else { return }
                    if end.x == start.x {
                        context.fill(Path(ellipseIn: CGRect(x: end.x - 1.4, y: end.y - 1.4, width: 2.8, height: 2.8)),
                                     with: .color(color))
                        return
                    }
                    let base = dual ? mid : size.height - inset
                    var fill = path
                    fill.addLine(to: CGPoint(x: end.x, y: base))
                    fill.addLine(to: CGPoint(x: start.x, y: base))
                    fill.closeSubpath()
                    context.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.42), color.opacity(0.035)]),
                                 startPoint: CGPoint(x: 0, y: index == 1 ? size.height : 0),
                                 endPoint: CGPoint(x: 0, y: base)))
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: tiny ? 1.5 : 2.1,
                                                                                 lineCap: .round, lineJoin: .round))
                }
                for sample in series.samples {
                    let next = point(sample, index == 1)
                    if start == nil || sample.restart {
                        finish()
                        start = next
                        path = Path()
                        path.move(to: next)
                    } else {
                        if paint.pattern == .scan, let end { path.addLine(to: CGPoint(x: next.x, y: end.y)) }
                        path.addLine(to: next)
                    }
                    end = next
                }
                finish()
                let selected = cursor.map { series.nearest($0) } ?? peak
                if let selected {
                    let pt = point(selected, index == 1)
                    if cursor != nil && index == 0 {
                        let rect = CGRect(x: pt.x - 0.5, y: 1, width: 1, height: size.height - 2)
                        context.fill(Path(rect), with: .color(paint.ink.opacity(0.65)))
                    }
                    let d: CGFloat = tiny ? 4 : 7
                    let dot = Path(ellipseIn: CGRect(x: pt.x-d/2, y: pt.y-d/2, width: d, height: d))
                    context.fill(dot, with: .color(color))
                    if !tiny { context.stroke(dot, with: .color(paint.base), lineWidth: 1.2) }
                }
            }
        }.accessibilityHidden(true)
    }
}

struct WidgetBar: View {
    let parts: [(Double, Color)]
    let paint: WidgetPaint
    var ticks = 0

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let radius = min(size.height / 2, paint.corner / 2)
            let track = Path(roundedRect: rect, cornerRadius: radius)
            if ticks > 0 {
                let step = size.width / CGFloat(ticks)
                var mask = Path()
                for i in 0..<ticks {
                    let bar = CGRect(x: CGFloat(i) * step, y: 0, width: max(1, step - 2), height: size.height)
                    mask.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.4, height: 1.4))
                }
                context.clip(to: mask)
            } else { context.clip(to: track) }
            context.fill(Path(rect), with: .color(paint.recess))
            var left: CGFloat = 0
            for (fraction, color) in parts where fraction > 0 && fraction.isFinite {
                let length = min(fraction, 1) * size.width
                let inset: CGFloat = ticks == 0 && left > 0 ? min(1.5, length * 0.08) : 0
                let part = CGRect(x: left + inset, y: 0, width: length - inset, height: size.height)
                context.fill(Path(part), with: .color(color))
                left += length
            }
        }.accessibilityHidden(true)
    }
}

struct WidgetArc: View {
    let fraction: Double?
    let color: Color
    let paint: WidgetPaint
    var ticks = false
    var body: some View {
        Canvas { context, size in
            let d = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let line = d * (ticks ? 0.069 : 0.096)
            let radius = (d - line) / 2
            let start: Double = ticks ? 135 : -90
            let sweep: Double = ticks ? 270 : 360
            func arc(_ fraction: Double, _ color: Color) {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .degrees(start),
                            endAngle: .degrees(start + sweep * min(1, max(0, fraction))), clockwise: false)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
            arc(1, paint.recess)
            if let fraction, fraction > 0 { arc(fraction, color) }
            if ticks {
                for i in 0...40 {
                    let angle = (start + sweep * Double(i) / 40) * .pi / 180
                    func mark(_ r: CGFloat) -> CGPoint {
                        CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
                    }
                    var path = Path()
                    path.move(to: mark(d * 0.405))
                    path.addLine(to: mark(d * (i % 5 == 0 ? 0.355 : 0.38)))
                    context.stroke(path, with: .color(paint.ink.opacity(i % 5 == 0 ? 0.8 : 0.34)), lineWidth: 1)
                }
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}
