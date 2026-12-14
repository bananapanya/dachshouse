import SwiftUI

extension WidgetFace {
    var companion: some View {
        let series = data.series(selected)
        let row = compact && showDog
        let layout = row ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        let edge = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return layout {
            if showDog { companionPortrait }
            Group {
                if row { companionStrip(series) }
                else { companionReadout(series) }
            }
            .padding(.horizontal, row ? 10 : 12)
            .frame(maxWidth: .infinity, maxHeight: row ? 46 : .infinity)
            .background(p.base.opacity(0.86), in: edge)
            .overlay(edge.strokeBorder(p.ink.opacity(0.11), lineWidth: 0.8))
        }.padding(compact ? 8 : 10)
    }

    private var companionPortrait: some View {
        let width: CGFloat = compact ? 116 : 148
        let height: CGFloat = compact ? 77 : 116
        return VStack(spacing: 1) {
            companionMessage
            ZStack {
                Image(systemName: "sparkles").foregroundStyle(p.secondary)
                    .font(.system(size: compact ? 14 : 17)).rotationEffect(.degrees(-14))
                    .offset(x: -width * 0.43, y: -height * 0.30).accessibilityHidden(true)
                Image(systemName: "heart.fill").foregroundStyle(p.tertiary)
                    .font(.system(size: compact ? 10 : 13)).rotationEffect(.degrees(17))
                    .offset(x: width * 0.41, y: -height * 0.36).accessibilityHidden(true)
                dog(height, width: width)
            }
        }.frame(width: compact ? nil : width, height: compact ? 110 : 156)
    }

    private var companionMessage: some View {
        let notice = data.notice
        let warning = moodWarning || notice != nil
        return HStack(spacing: 5) {
            Image(systemName: warning ? "exclamationmark.circle.fill" : "pawprint.fill")
                .accessibilityHidden(true)
            Text(notice ?? data.mood.title)
        }
        .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
        .foregroundStyle(p.base)
        .padding(.horizontal, 11).padding(.vertical, 5).padding(.bottom, showDog ? 7 : 0)
        .background(CompanionBubble(tail: showDog).fill(warning ? p.alert : p.primary))
    }

    private func companionStrip(_ series: WidgetSeries) -> some View {
        HStack(spacing: 7) {
            if metric == .network {
                VStack(alignment: .leading, spacing: 2) {
                    transferLine(down: true)
                    transferLine(down: false)
                }.frame(width: 87, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Label(selected.label, systemImage: selected.icon).font(.system(size: 10, weight: .semibold))
                    Text(value).font(p.number(metric == .disk ? 15 : 17)).foregroundStyle(highlighted)
                }.layoutPriority(1)
            }
            if metric == .battery && data.battery == nil {
                Text(data.powerStatus).font(.system(size: 10, weight: .medium)).foregroundStyle(p.muted)
            } else {
                companionPlot(series).frame(minWidth: 28, maxWidth: .infinity).frame(height: 28)
            }
            if summary {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("메모리").font(.system(size: 10, weight: .semibold))
                    Text(data.value(.memory)).font(p.number(17)).foregroundStyle(data.warning(.memory) ? p.alert : p.secondary)
                }.layoutPriority(1)
            }
        }
    }

    private func companionReadout(_ series: WidgetSeries) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                heading(metric)
                Spacer(minLength: 0)
                if !showDog { companionMessage }
                else if series.samples.count > 1 {
                    Text(series.span).font(.system(size: 10, weight: .medium)).foregroundStyle(p.muted)
                }
            }
            if metric == .network {
                transferLine(down: true)
                transferLine(down: false)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if summary { Text("CPU").font(.caption.bold()) }
                    Text(value).font(p.number(metric == .disk ? 22 : 28)).foregroundStyle(highlighted)
                }
                if !summary {
                    Text(metric == .memory ? data.pressure : data.detail(metric))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(p.muted)
                }
            }
            companionPlot(series).frame(maxWidth: .infinity, maxHeight: .infinity)
            if summary {
                HStack(spacing: 9) {
                    mini(.memory, size: 14)
                    mini(data.hasBattery ? .battery : .disk, size: 14)
                }
            }
        }.padding(.vertical, 10)
    }

    private func transferLine(down: Bool) -> some View {
        let speed = down ? value : data.upstream
        return HStack(spacing: 3) {
            Image(systemName: down ? "arrow.down" : "arrow.up")
            Text(speed)
        }.font(p.number(compact && showDog ? 11 : 16))
            .foregroundStyle(down ? p.primary : p.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((down ? "다운로드 " : "업로드 ") + speed)
    }

    @ViewBuilder private func companionPlot(_ series: WidgetSeries) -> some View {
        if series.samples.count > 1 {
            WidgetPlot(series: series, paint: p, tiny: compact && showDog)
        } else if data.fraction(selected) != nil {
            meter(selected).frame(height: 6)
        } else {
            Image(systemName: "ellipsis").foregroundStyle(p.muted).accessibilityHidden(true)
        }
    }
}

private struct CompanionBubble: Shape {
    let tail: Bool
    func path(in rect: CGRect) -> Path {
        let body = rect.divided(atDistance: tail ? 7 : 0, from: .maxYEdge).remainder
        var path = Path(roundedRect: body, cornerRadius: body.height / 2)
        if tail {
            let x = body.midX + 4, y = body.maxY
            path.move(to: CGPoint(x: x + 5, y: y))
            path.addQuadCurve(to: CGPoint(x: x - 6, y: y + 7), control: CGPoint(x: x + 3, y: y + 6))
            path.addQuadCurve(to: CGPoint(x: x - 5, y: y), control: CGPoint(x: x - 4, y: y + 4))
            path.closeSubpath()
        }
        return path
    }
}
