import SwiftUI

// Keep pointer motion local to this graph. A gap never snaps to a reading on the other side.
struct WidgetHistory: View {
    let face: WidgetFace
    let series: WidgetSeries
    @HouseState private var cursor: Double?

    init(face: WidgetFace) {
        self.face = face
        series = face.data.series(face.selected)
    }

    var body: some View {
        let p = face.p
        let metric = face.selected
        let sample = cursor.map { series.nearest($0) } ?? series.samples.last
        let dual = metric == .network
        let compact = face.compact
        let usual = compact || face.summary ? nil : face.data.comparison(metric)
        let main = sample.map { series.text($0.value) } ?? "—"
        let detail = dual ? "↑ " + TransferRate.text(sample?.secondary) : (series.change ?? "—")
        let stacked = compact && (dual || metric == .disk || metric == .memory)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                face.heading(metric, label: metric == .memory ? "메모리 사용" : nil)
                Spacer(minLength: 1)
                Text(cursor == nil ? series.span : sample.map { WidgetFace.widgetTime($0.date, seconds: true) } ?? "측정 공백")
                    .font(.system(size: compact ? 10 : 11, weight: .semibold)).foregroundStyle(p.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text((dual ? "↓ " : "") + main).font(p.number(compact ? (dual ? 16 : 23) : 30)).tracking(-0.6)
                    .foregroundStyle(dual ? p.primary : p.ink).layoutPriority(1)
                if !stacked {
                    Spacer(minLength: 0)
                    if cursor == nil || dual {
                        Text(detail).font(p.number(compact ? 11 : 14)).foregroundStyle(dual ? p.secondary : p.primary)
                    } else if let sample, metric == .battery {
                        face.badge(sample.plugged ? "전원 연결" : "배터리 사용")
                    }
                }
            }.frame(height: compact ? 26 : 34)
            if stacked {
                Text(cursor == nil || dual ? detail : "선택한 시점")
                    .font(p.number(12)).foregroundStyle(dual ? p.secondary : p.primary)
            }
            if series.samples.count < 2 {
                HStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                    Text(metric == .battery && !face.data.hasBattery ? "내장 배터리 없음" : "다음 측정 대기 중")
                }.font(.caption.weight(.semibold)).foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(p.recess, in: RoundedRectangle(cornerRadius: p.corner))
            } else {
                GeometryReader { area in
                    WidgetPlot(series: series, paint: p, cursor: cursor, baseline: usual?.baseline)
                        .contentShape(Rectangle())
                        .onContinuousHover { event in
                            switch event {
                            case .active(let point):
                                cursor = min(1, max(0, (point.x - 4) / max(1, area.size.width - 8)))
                            case .ended: cursor = nil
                            }
                        }
                }
            }
            HStack(spacing: 5) {
                if let first = series.samples.first, let last = series.samples.last {
                    let seconds = series.duration < 120
                    Text(WidgetFace.widgetTime(first.date, seconds: seconds))
                    Spacer(minLength: 0)
                    if compact && face.summary {
                        Text("램 " + face.data.value(.memory))
                        Spacer(minLength: 0)
                    } else if !compact {
                        if face.summary {
                            Text("메모리 " + face.data.value(.memory) + " · " + face.data.pressure)
                        } else if metric == .battery {
                            Label("전원 연결 구간", systemImage: "bolt.fill").foregroundStyle(p.secondary)
                        } else if dual {
                            Text(series.change ?? "")
                        } else if let usual {
                            HStack(spacing: 4) {
                                if (series.lower...series.upper).contains(usual.baseline) {
                                    HStack(spacing: 3) { Rectangle(); Rectangle() }
                                        .frame(width: 13, height: 1.5).accessibilityHidden(true)
                                }
                                Text("평소 " + series.text(usual.baseline))
                                if usual.high { Image(systemName: "arrow.up.circle.fill").foregroundStyle(p.alert) }
                            }.foregroundStyle(p.secondary)
                        } else if let high = series.samples.map(\.value).max() {
                            Text("최고 " + series.text(high))
                        }
                        Spacer(minLength: 0)
                    }
                    Text(WidgetFace.widgetTime(last.date, seconds: seconds))
                }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(p.muted).frame(height: 12)
        }.padding(compact ? 13 : 16)
            .onChange(of: metric) { _, _ in cursor = nil }
            // The plot leaves without ending its hover.
            .onChange(of: series.samples.count < 2) { _, _ in cursor = nil }
    }

}

extension WidgetFace {
    static func widgetTime(_ date: Date, seconds: Bool = false) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        let label = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return seconds ? label + String(format: ":%02d", c.second ?? 0) : label
    }

    @ViewBuilder var gauges: some View {
        if metric == .network {
            networkRings
        } else if summary {
            let third: WidgetContent = data.hasBattery ? .battery : .disk
            let size: CGFloat = compact ? 103 : 143
            let layout = compact ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 19))
            layout {
                ZStack {
                    WidgetArc(fraction: data.fraction(.cpu), color: p.primary, paint: p)
                    WidgetArc(fraction: data.fraction(.memory), color: p.secondary, paint: p).padding(size * 0.123)
                    WidgetArc(fraction: data.fraction(third), color: p.tertiary, paint: p).padding(size * 0.222)
                    if showDog { dog(size * 0.27, width: size * 0.36, pose: .peek) }
                    else { Image(systemName: "desktopcomputer").font(.title3) }
                }.frame(width: size, height: size)
                if compact {
                    HStack(spacing: 12) {
                        ringKey(.cpu, p.primary)
                        ringKey(.memory, p.secondary)
                        ringKey(third, p.tertiary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        badge(data.mood.title, warning: moodWarning)
                        key("CPU", data.value(.cpu), p.primary, size: 17)
                        key("메모리", data.value(.memory), p.secondary, size: 17)
                        key(third.label, data.value(third), p.tertiary, size: 17)
                    }
                }
            }.padding(compact ? 11 : 16)
        } else {
            HStack(spacing: 16) {
                ZStack {
                    WidgetArc(fraction: data.fraction(metric), color: highlighted, paint: p, ticks: true)
                    VStack(spacing: 4) {
                        heading(metric)
                        Text(value).font(p.number(metric == .disk ? 20 : 28)).tracking(-0.7)
                            .frame(width: 103)
                    }
                    if compact {
                        Text(data.detail(metric)).font(.caption.weight(.semibold))
                            .frame(width: 126, height: 20).offset(y: 61)
                    }
                }.frame(width: 146, height: 146)
                if !compact {
                    VStack(alignment: .leading, spacing: 9) {
                        dog(51, width: 93)
                        Text(data.detail(metric)).font(.callout.weight(.semibold))
                        WidgetPlot(series: data.series(metric), paint: p, tiny: true).frame(height: showDog ? 32 : 65)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(15)
        }
    }

    private var networkRings: some View {
        let series = data.series(.network)
        let rate = data.network.rate
        let size: CGFloat = compact ? 77 : 133
        let layout = compact ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 19))
        return layout {
            ZStack {
                WidgetArc(fraction: rate.map { series.fraction($0.down) }, color: p.primary, paint: p)
                WidgetArc(fraction: rate.map { series.fraction($0.up) }, color: p.secondary, paint: p)
                    .padding(size * 0.134)
                Image(systemName: "arrow.up.arrow.down").font(.system(size: size * 0.18, weight: .semibold))
            }.frame(width: size, height: size)
            VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                speed(true)
                speed(false)
                let peak = series.samples.map { max($0.value, $0.secondary ?? 0) }.max()
                Text("최근 최고 " + TransferRate.text(peak)).font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
            }.frame(width: compact ? 112 : 162, alignment: .leading)
        }.padding(12)
    }

    private func ringKey(_ item: WidgetContent, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(item.label).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            Text(data.value(item)).font(p.number(13))
        }
    }

    var landscape: some View {
        ZStack(alignment: .bottomTrailing) {
            dog(compact ? 53 : 94, width: compact ? 85 : 137).padding(.bottom, 9).padding(.trailing, 8)
            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                HStack {
                    heading(metric)
                    Spacer(minLength: 2)
                    if summary && !compact { badge(data.mood.title, warning: moodWarning) }
                }
                if summary {
                    HStack(spacing: 12) {
                        mini(.cpu, size: compact ? 18 : 22)
                        mini(.memory, size: compact ? 18 : 22)
                    }
                    if compact && showDog {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(data.hasBattery ? "배터리" : "여유 공간").font(.caption)
                            Text(data.value(data.hasBattery ? .battery : .disk)).font(p.number(14))
                        }.frame(width: 62, alignment: .leading)
                    } else {
                        HStack(spacing: 12) {
                            mini(.disk, size: compact ? 13 : 16)
                            if data.hasBattery { mini(.battery, size: 16) }
                        }
                    }
                } else {
                    Text((metric == .network ? "↓ " : "") + value).font(p.number(compact ? 22 : 31))
                    Text(data.detail(metric)).font(.caption.weight(.semibold))
                    if metric == .network {
                        WidgetPlot(series: data.series(.network), paint: p, tiny: true)
                            .frame(height: compact ? 21 : 29)
                    } else { meter(metric, ticks: 24).frame(height: compact ? 7 : 10) }
                }
                Spacer(minLength: 0)
            }.padding(compact ? 12 : 14)
                .frame(width: compact ? 176 : (showDog ? 198 : 322), height: compact ? 176 : 150)
                .background(!compact ? p.card : .clear, in: RoundedRectangle(cornerRadius: p.corner))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, compact ? 0 : 14)
        }
    }

    var clock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 2) {
                TimelineView(.everyMinute) { tick in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tick.date, format: .dateTime.month().day().weekday(.wide)).font(.caption.bold())
                        Text(Self.widgetTime(tick.date))
                            .font(p.number(compact ? 34 : 53, .heavy)).tracking(-1.7)
                    }
                }
                Spacer(minLength: 0)
                dog(compact ? 38 : 74, width: compact ? 44 : 117)
            }.padding(.horizontal, compact ? 12 : 18).frame(maxHeight: .infinity)
            HStack(spacing: compact ? 12 : 18) {
                if summary {
                    mini(.cpu)
                    mini(.memory)
                    if !compact { mini(.disk) }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(metric.label).font(.caption.weight(.semibold))
                        Text((metric == .network ? "↓ " : "") + value).font(p.number(18))
                        if metric == .network { Text("↑ " + data.upstream).font(p.number(11)) }
                    }
                    if !compact || metric != .network {
                        WidgetPlot(series: data.series(metric), paint: p, tiny: true)
                            .frame(minWidth: 37, maxWidth: .infinity, maxHeight: 35)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).frame(height: 65).background(p.base.opacity(0.90))
        }
    }

    var track: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 13) {
                if summary {
                    mini(.cpu, size: 20)
                    mini(.memory, size: 20)
                    if !compact { mini(.disk) }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        heading(metric)
                        Text((metric == .network ? "↓ " : "") + value).font(p.number(compact ? 21 : 25))
                    }
                    if !compact { Spacer(minLength: 0); badge(data.detail(metric)) }
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if !compact {
                    let series = data.series(.cpu)
                    VStack(alignment: .leading, spacing: 5) {
                        if selected == .cpu {
                            Text(series.span + " · 최고 " + cpuPercent(series.samples.map(\.value).max()))
                                .font(.caption.weight(.semibold))
                        } else {
                            Text("CPU  " + data.value(.cpu)).font(p.number(12))
                        }
                        WidgetPlot(series: series, paint: p, tiny: true).frame(height: 35)
                    }.padding(.bottom, 3)
                }
                Group {
                    if style.usesDachsMotion {
                        WidgetDachs(age: age, movement: style.movement ?? .run,
                                    finish: style.monochromeDachs == true ? (p.dark ? .white : .black) : .color)
                    } else {
                        RunningDachs(age: age, pet: style.pet)
                    }
                }.frame(width: compact ? 119 : 135, height: compact ? 67 : 76).frame(maxWidth: .infinity)
            }
            HStack(spacing: 5) {
                if compact && selected != .cpu {
                    Text("CPU " + data.value(.cpu)).font(.system(size: 10, weight: .semibold)).fixedSize()
                }
                meter(.cpu, ticks: compact ? 18 : 38).frame(height: 7)
            }.accessibilityElement().accessibilityLabel("CPU " + data.value(.cpu))
        }.padding(15)
    }

    var strip: some View {
        HStack(spacing: compact ? 8 : 14) {
            if summary {
                mini(.cpu)
                mini(.memory)
                if !compact {
                    mini(.disk, size: 14)
                    if data.hasBattery { mini(.battery) }
                }
            } else if metric == .network {
                if compact {
                    VStack(spacing: 3) { speed(true); speed(false) }
                } else {
                    speed(true)
                    WidgetPlot(series: data.series(.network), paint: p, tiny: true).frame(width: 64, height: 38)
                    speed(false)
                }
            } else {
                WidgetArc(fraction: data.fraction(metric), color: highlighted, paint: p)
                    .frame(width: compact ? 34 : 43)
                    .overlay(Image(systemName: metric.icon).font(.system(size: 12, weight: .semibold)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.label).font(.caption.weight(.medium)).foregroundStyle(p.muted)
                    Text(value).font(p.number(compact ? 17 : 21)).minimumScaleFactor(0.6)
                }.layoutPriority(1)
                if !compact {
                    WidgetPlot(series: data.series(metric), paint: p, tiny: true).frame(minWidth: 40, maxWidth: .infinity)
                        .frame(height: 38)
                    dog(38, width: 50)
                }
            }
        }.padding(.horizontal, compact ? 13 : 16)
    }
}
