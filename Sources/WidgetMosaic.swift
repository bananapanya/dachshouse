import SwiftUI

extension WidgetSkin {
    enum Instrument { case needle, orbit, scope, meter, tile }
    var instrument: Instrument {
        switch self {
        case .cream, .walnut: return .needle
        case .moon, .aurora, .snow, .liquid, .frost, .oceanDay, .oceanNight, .irisDay, .irisNight: return .orbit
        case .terminal, .blueprint, .neon: return .scope
        case .graphite, .monoDay, .monoNight: return .meter
        default: return .tile
        }
    }
}

extension WidgetFace {
    var mosaic: some View {
        let list = style.metrics
        return GeometryReader { proxy in
            let gap: CGFloat = compact ? 5 : 7
            let w = (proxy.size.width - gap) / 2
            let h = (proxy.size.height - gap) / 2
            HStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { column in
                    let full = list.count == 2 || (list.count == 3 && column == 0)
                    VStack(spacing: gap) {
                        ForEach(0..<(full ? 1 : 2), id: \.self) { row in
                            let index = list.count == 3 ? column + row : column + row * 2
                            InstrumentTile(metric: list[index], data: data, skin: style.skin,
                                           compact: compact, tall: full, index: index)
                                .frame(width: w, height: full ? proxy.size.height : h)
                        }
                    }
                }
            }
        }.padding(compact ? 8 : 10)
    }
}

private struct InstrumentTile: View {
    let metric: WidgetContent
    let data: WidgetData
    let skin: WidgetSkin
    let compact, tall: Bool
    let index: Int
    // Both wooden frames use the same light dial face, even inside dark walnut.
    private var p: WidgetPaint { kind == .needle ? WidgetSkin.cream.paint : skin.paint }
    private var kind: WidgetSkin.Instrument { skin.instrument }
    private var tone: Color {
        if data.warning(metric) || data.comparison(metric)?.high == true { return p.alert }
        if kind == .meter || kind == .scope { return p.primary }
        return [p.primary, p.secondary, p.tertiary, p.primary][index % 4]
    }
    private var value: String {
        if metric == .network { return transfer(data.network.rate?.down, arrow: "↓") }
        if metric == .disk, compact, let bytes = data.storage?.free, bytes >= 1_000_000 {
            let scale: Double = bytes >= 1_000_000_000_000 ? 1e12 : bytes >= 1_000_000_000 ? 1e9 : 1e6
            let unit = scale == 1e12 ? "TB" : scale == 1e9 ? "GB" : "MB"
            return (Double(bytes) / scale).formatted(.number.grouping(.never).precision(.significantDigits(1...3))) + unit
        }
        return data.value(metric)
    }
    private func transfer(_ rate: Double?, arrow: String) -> String {
        let text = TransferRate.text(rate, compact: compact)
        if !compact { return arrow + " " + text }
        return arrow + text + (text == "—" ? "" : "/s")
    }
    private var detail: String {
        switch metric {
        case .memory: return data.pressure
        case .disk: return cpuPercent(data.fraction(.disk)) + " 여유"
        case .network: return transfer(data.network.rate?.up, arrow: "↑")
        case .battery: return data.powerStatus
        default: return data.comparison(metric)?.label ?? data.detail(metric)
        }
    }

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: kind == .scope ? 5 : p.corner, style: .continuous)
        ZStack {
            if kind == .needle {
                LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.8), Color(red: 0.96, green: 0.78, blue: 0.5)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                edge.fill(kind == .scope || kind == .meter ? Color.black.opacity(p.dark ? 0.24 : 0.07) : p.card)
            }
            if kind == .needle && metric != .network {
                analog.foregroundStyle(Color(red: 0.26, green: 0.15, blue: 0.08))
            } else {
                digital
                    .foregroundStyle(kind == .needle ? Color(red: 0.26, green: 0.15, blue: 0.08) : p.ink)
            }
        }.clipShape(edge)
            .overlay(edge.strokeBorder(kind == .needle ? .black.opacity(0.24) : tone.opacity(kind == .scope ? 0.42 : 0.20)))
            .accessibilityElement(children: .ignore).accessibilityLabel(metric.label + " " + value + " " + detail)
    }

    private var title: some View {
        HStack(spacing: 4) {
            if !compact || tall { Image(systemName: metric.icon) }
            Text(metric.label)
        }.font(.system(size: compact ? 10 : 11, weight: .semibold))
    }

    private var numeral: some View {
        let size: CGFloat = compact ? (metric == .disk ? 13 : metric == .network ? 11 : 18) : (tall ? 27 : 20)
        return Text(value).font(p.number(size)).tracking(-0.35).minimumScaleFactor(0.58)
    }

    private var analog: some View {
        VStack(spacing: compact ? 1 : 2) {
            if !compact && !tall {
                HStack { title; Spacer(minLength: 4); numeral }
            } else {
                title
            }
            Needle(fraction: data.fraction(metric)).frame(maxHeight: tall ? 63 : 36)
            if compact || tall { numeral }
            if !compact && tall { Text(detail).font(.caption.weight(.semibold)) }
        }.padding(.horizontal, compact ? 6 : 11).padding(.vertical, compact ? 6 : 8)
    }

    private var digital: some View {
        let ring = kind == .orbit && metric != .network
        return VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            if ring && !tall {
                if compact {
                    HStack(spacing: 3) {
                        WidgetArc(fraction: data.fraction(metric), color: tone, paint: p)
                            .frame(width: 17, height: 17)
                        title
                    }
                    numeral
                } else {
                    HStack(spacing: 11) {
                        orbit.frame(width: 51)
                        VStack(alignment: .leading, spacing: 2) { title; numeral }
                    }
                }
            } else {
                HStack {
                    title
                    Spacer(minLength: 1)
                    if !compact && kind == .scope {
                        Text(String(format: "%02d", index+1)).font(p.number(10)).foregroundStyle(tone)
                    }
                }
                if ring && tall { orbit.frame(height: compact ? 55 : 65).frame(maxWidth: .infinity) }
                if !compact && !tall && kind == .tile && metric != .network {
                    HStack(spacing: 6) {
                        numeral.layoutPriority(1)
                        WidgetPlot(series: data.series(metric), paint: p, tiny: true).frame(height: 22)
                    }
                } else {
                    numeral.foregroundStyle(kind == .scope || kind == .meter ? tone : p.ink)
                }
                if metric == .network {
                    Text(detail).font(p.number(compact ? 10 : 12)).minimumScaleFactor(0.6)
                    if tall { WidgetPlot(series: data.series(metric), paint: p, tiny: true).frame(height: 35) }
                } else {
                    if kind == .scope || (tall && !ring && kind != .meter) {
                        WidgetPlot(series: data.series(metric), paint: p, tiny: true)
                            .frame(height: tall ? 40 : 14)
                    } else if !ring || !tall {
                        WidgetBar(parts: [(data.fraction(metric) ?? 0, tone)], paint: p,
                                  ticks: kind == .meter ? (compact ? 10 : 18) : 0)
                            .frame(height: kind == .meter ? (tall ? 31 : 13) : 5)
                    }
                    if tall && !compact { Text(detail).font(.caption.weight(.medium)).foregroundStyle(p.muted) }
                }
            }
        }.padding(.horizontal, compact ? 7 : 11).padding(.vertical, compact ? 6 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var orbit: some View {
        WidgetArc(fraction: data.fraction(metric), color: tone, paint: p)
            .shadow(color: tone.opacity(0.4), radius: 5)
            .overlay(Image(systemName: metric.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tone))
    }
}

private struct Needle: View {
    let fraction: Double?
    var body: some View {
        Canvas { context, size in
            let pivot = CGPoint(x: size.width/2, y: size.height-3)
            let radius = min(size.width * 0.57, size.height * 1.38)
            let ink = Color(red: 0.25, green: 0.15, blue: 0.09)
            let red = Color(red: 0.74, green: 0.17, blue: 0.09)
            let offset = max(0, radius - size.height + 4)
            func point(_ mark: Double, _ distance: CGFloat) -> CGPoint {
                let angle = (mark * 116 - 148) * .pi / 180
                return CGPoint(x: pivot.x + distance * cos(angle), y: pivot.y + offset + distance * sin(angle))
            }
            for i in 0...24 {
                let ratio = Double(i) / 24
                var tick = Path()
                tick.move(to: point(ratio, radius))
                tick.addLine(to: point(ratio, radius * (i % 6 == 0 ? 0.76 : 0.89)))
                context.stroke(tick, with: .color(ink.opacity(i % 6 == 0 ? 1 : 0.58)), lineWidth: i % 6 == 0 ? 1.35 : 0.75)
            }
            if let fraction {
                var arm = Path()
                arm.move(to: pivot)
                arm.addLine(to: point(min(1, max(0, fraction)), radius * 0.93))
                context.stroke(arm, with: .color(red), style: .init(lineWidth: 2, lineCap: .round))
                context.fill(Path(ellipseIn: CGRect(x: pivot.x-3, y: pivot.y-3, width: 6, height: 6)), with: .color(ink))
            }
        }.accessibilityHidden(true)
    }
}
