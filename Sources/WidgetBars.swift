import SwiftUI

extension WidgetFace {
    var columns: some View { WidgetColumns(face: self) }
}

// Keep the timestamp and both directions of a real observation together.
// Reserve the last column for the current value, even during a short spike.
struct WidgetBarSamples {
    let slots: [WidgetSeries.Sample?]

    init(_ series: WidgetSeries, compact: Bool) {
        let samples = series.samples
        guard let last = samples.last, series.duration > 0 else {
            slots = samples.map { $0 }
            return
        }
        let limit = compact ? 20 : 36
        var count = min(limit, samples.count)
        if count < limit && samples.dropFirst().contains(where: \.restart) {
            let intervals = zip(samples, samples.dropFirst()).compactMap { previous, next in
                next.restart ? nil : next.date.timeIntervalSince(previous.date)
            }.sorted()
            if intervals.isEmpty { count = limit }
            else {
                let estimate = series.duration / intervals[intervals.count / 2] + 1
                count = max(count, Int(min(Double(limit), estimate.rounded())))
            }
        }
        var result = [WidgetSeries.Sample?](repeating: nil, count: count)
        let showMinimum = series.metric == .disk || series.metric == .battery
        func rank(_ sample: WidgetSeries.Sample) -> Double {
            showMinimum ? -sample.value : max(sample.value, sample.secondary ?? sample.value)
        }
        for sample in samples.dropLast() {
            let index = min(count - 2, Int((series.position(sample) * Double(count - 1)).rounded()))
            if let prior = result[index], rank(prior) > rank(sample) { continue }
            result[index] = sample
        }
        // Slower measuring leaves columns between two readings empty. Only an interruption stays blank.
        for index in 0..<(count - 1) where result[index] == nil {
            result[index] = series.nearest(Double(index) / Double(count - 1))
        }
        result[count - 1] = last
        slots = result
    }

    func index(at position: Double) -> Int? {
        guard !slots.isEmpty, position.isFinite else { return nil }
        return min(slots.count - 1, Int(min(1, max(0, position)) * Double(slots.count)))
    }
}

private struct WidgetColumns: View {
    let face: WidgetFace
    let series: WidgetSeries
    let bars: WidgetBarSamples
    @HouseState private var cursor: Double?

    init(face: WidgetFace) {
        self.face = face
        series = face.data.series(face.selected)
        bars = WidgetBarSamples(series, compact: face.compact)
    }

    private var p: WidgetPaint { face.p }
    private var compact: Bool { face.compact }
    private var dual: Bool { face.selected == .network }
    private var scale: Double {
        switch face.selected {
        case .memory: return face.data.memory.map { Double($0.total) } ?? series.upper
        case .disk: return face.data.storage.map { Double($0.total) } ?? series.upper
        default: return series.upper
        }
    }

    var body: some View {
        let hit = cursor.flatMap(bars.index(at:))
        let sample = hit.map { bars.slots[$0] } ?? series.samples.last
        let title = face.summary ? "내 Mac · CPU" : face.selected == .memory ? "메모리 사용" : face.selected.label
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                face.heading(face.metric, label: title)
                Spacer(minLength: 1)
                Text(hit == nil ? series.span : sample.map { WidgetFace.widgetTime($0.date, seconds: true) } ?? "측정 공백")
                    .font(.system(size: compact ? 10 : 11, weight: .semibold))
                    .foregroundStyle(hit == nil ? p.muted : p.primary)
            }
            reading(sample).frame(height: compact ? (dual ? 36 : 28) : 35)
            if bars.slots.count < 2 {
                Label(face.selected == .battery && !face.data.hasBattery ? "내장 배터리 없음" : "다음 측정 대기 중",
                      systemImage: "chart.bar.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(p.recess, in: RoundedRectangle(cornerRadius: p.corner))
            } else {
                GeometryReader { area in
                    plot(hit: hit).contentShape(Rectangle())
                        .onContinuousHover { event in
                            switch event {
                            case .active(let location): cursor = location.x / max(1, area.size.width)
                            case .ended: cursor = nil
                            }
                        }
                }.accessibilityHidden(true)
                axis
            }
        }.padding(compact ? 13 : 15)
            .onChange(of: face.metric) { _, _ in cursor = nil }
            .onChange(of: bars.slots.count < 2) { _, _ in cursor = nil }
    }

    @ViewBuilder private func reading(_ sample: WidgetSeries.Sample?) -> some View {
        if dual {
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Label(TransferRate.text(sample?.value), systemImage: "arrow.down.circle.fill")
                    .accessibilityLabel("다운로드 " + TransferRate.text(sample?.value))
                    .foregroundStyle(p.primary).frame(maxWidth: .infinity, alignment: .leading)
                Label(TransferRate.text(sample?.secondary), systemImage: "arrow.up.circle.fill")
                    .accessibilityLabel("업로드 " + TransferRate.text(sample?.secondary))
                    .foregroundStyle(p.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.font(p.number(compact ? 14 : 19))
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(sample.map { series.text($0.value) } ?? "—")
                    .font(p.number(compact ? 23 : 30)).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(cursor == nil && face.data.warning(face.selected) ? p.alert : p.ink)
                Spacer(minLength: 0)
                if let sample {
                    Text(detail(sample)).font(.system(size: compact ? 11 : 12, weight: .semibold)).fixedSize()
                        .foregroundStyle(sample.plugged ? p.secondary : p.muted)
                }
            }
        }
    }

    private func detail(_ sample: WidgetSeries.Sample) -> String {
        if face.summary && cursor == nil {
            let ram = (compact ? "램 " : "메모리 ") + face.data.value(.memory)
            return compact ? ram : ram + " · 여유 " + face.data.value(.disk)
        }
        switch face.selected {
        case .memory, .disk:
            let percent = cpuPercent(sample.value / scale)
            return compact ? percent : percent + " · 전체 " + series.text(scale)
        case .battery:
            return sample.plugged ? "전원 연결" : "배터리 사용"
        default:
            return "최고 " + cpuPercent(series.samples.map(\.value).max())
        }
    }

    private var axis: some View {
        HStack(spacing: 4) {
            if let first = series.samples.first, let last = series.samples.last {
                let seconds = series.duration < 180
                Text(WidgetFace.widgetTime(first.date, seconds: seconds))
                Spacer(minLength: 0)
                if face.selected == .battery, bars.slots.contains(where: { $0?.plugged == true }) {
                    Label("전원 연결", systemImage: "bolt.fill").foregroundStyle(p.secondary)
                } else if !compact {
                    if dual {
                        Text("최고 ↓ " + TransferRate.text(series.samples.map(\.value).max()))
                    } else if face.selected == .cpu {
                        Text("CPU 사용률 · 0–100%")
                    } else if let change = series.change {
                        Text(change)
                    }
                }
                Spacer(minLength: 0)
                Text(WidgetFace.widgetTime(last.date, seconds: seconds))
            }
        }.font(.system(size: 10, weight: .medium)).foregroundStyle(p.muted)
    }

    private func plot(hit: Int?) -> some View {
        let upper = scale
        return Canvas { context, size in
            let pitch = size.width / CGFloat(bars.slots.count)
            let width = min(20, pitch * 0.72)
            let base = dual ? size.height / 2 : size.height - 2
            let height = base - 2
            guard height > 0, width > 0, upper > 0 else { return }
            for step in 0...2 {
                let y = 2 + CGFloat(step) * (size.height - 4) / 2
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                let baseline = step == (dual ? 1 : 2)
                context.stroke(line, with: .color(p.ink.opacity(baseline ? 0.32 : 0.14)),
                               style: StrokeStyle(lineWidth: 0.7, dash: baseline ? [] : [2, 3]))
            }
            for (index, sample) in bars.slots.enumerated() {
                let x = (CGFloat(index) + 0.5) * pitch
                let active = hit == index
                if active {
                    let track = CGRect(x: x - width / 2 - 1, y: 0, width: width + 2, height: size.height)
                    context.fill(Path(roundedRect: track, cornerRadius: width / 2), with: .color(p.recess))
                }
                guard let sample else { continue }
                func draw(_ value: Double, _ color: Color, below: Bool = false) {
                    guard value.isFinite, value >= 0 else { return }
                    let length = max(1.3, min(1, value / upper) * height)
                    let rect = CGRect(x: x - width / 2, y: below ? base + 0.7 : base - length - 0.7,
                                      width: width, height: length)
                    let radius = min(width / 2, length / 2)
                    let bar = Path(roundedRect: rect, cornerRadius: radius)
                    let emphasis = active || (hit == nil && index == bars.slots.count - 1)
                    let alpha = emphasis ? 1.0 : hit == nil ? 0.86 : 0.5
                    let tip = CGPoint(x: x, y: below ? rect.maxY : rect.minY)
                    let colors = [color.opacity(alpha), color.opacity(alpha * (emphasis ? 0.85 : 0.5))]
                    context.fill(bar, with: .linearGradient(Gradient(colors: colors), startPoint: tip,
                                                            endPoint: CGPoint(x: x, y: base)))
                    if emphasis { context.stroke(bar, with: .color(color), lineWidth: 0.8) }
                }
                draw(sample.value, sample.plugged ? p.secondary : p.primary)
                if dual, let upload = sample.secondary { draw(upload, p.secondary, below: true) }
            }
        }
    }
}
