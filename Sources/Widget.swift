import SwiftUI

struct WidgetCard: View {
    @ObservedObject var model: HouseModel
    var id: String? = nil
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor

    @Environment(\.colorScheme) private var scheme

    /// The face only ever sees a skin with colors of its own.
    private var shown: WidgetOptions {
        var style = model.widgetBoard[id ?? model.widgetBoard.selection]
        style.skin = style.skin.resolved(night: scheme == .dark)
        return style
    }

    var body: some View {
        let style = shown
        let diagnostic = style.design == .vitals
        let data = WidgetData(cpu: memory.cpu, cpuHistory: memory.cpuHistory, memory: memory.reading,
                              memoryHistory: memory.history.recent, disk: model.disk, diskHistory: model.history.points,
                              battery: battery.reading, hasBattery: battery.hasBattery, chargeHistory: battery.points,
                              network: network.history, mood: model.mood(memory: memory, battery: battery),
                              reference: memory.widgetReference,
                              thermal: diagnostic ? ProcessInfo.processInfo.thermalState : nil,
                              latest: diagnostic ? model.timeline(memory, battery, scope: .latest).first : nil,
                              week: model.care.week, sustainedCPU: memory.diagnostics.load.sustained)
        WidgetFace(style: style, data: data, defaultAge: model.menuOptions.age, desktop: id != nil)
    }
}

struct WidgetFace: View {
    let style: WidgetOptions
    let data: WidgetData
    let defaultAge: DachsAge
    var desktop = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var compact: Bool { style.compact }
    var metric: WidgetContent { style.content }
    var p: WidgetPaint { style.skin.paint }
    var age: DachsAge { style.age ?? defaultAge }
    var summary: Bool { metric == .summary }
    var showDog: Bool { style.hideMascot != true }
    var selected: WidgetContent { summary ? .cpu : metric }
    var value: String { data.value(selected) }
    var highlighted: Color { data.warning(selected) ? p.alert : p.primary }

    var body: some View {
        let scenic = [.classic, .clock, .track].contains(style.design)
        let edge = RoundedRectangle(cornerRadius: p.radius, style: .continuous)
        let glass = desktop && style.skin.glass && !reduceTransparency && contrast != .increased
        ZStack {
            if glass { WidgetGlass(dark: p.dark).allowsHitTesting(false).accessibilityHidden(true) }
            style.skin.backdrop(scenic: scenic, translucent: glass)
            if style.decoration != .still && contrast != .increased {
                WidgetDecoration(effect: style.decoration, paint: p)
            }
            switch style.design {
            case .instruments: instruments
            case .mix: mosaic
            case .dials: dials
            case .columns: columns
            case .compare: comparisonChart
            case .companion: companion
            case .history: WidgetHistory(face: self)
            case .vitals: vitals
            case .week: WidgetWeek(face: self)
            case .gauges: gauges
            case .classic: landscape
            case .clock: clock
            case .track: track
            case .strip: strip
            }
        }
        .frame(width: style.width, height: style.height)
        .foregroundStyle(p.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
        .clipShape(edge)
        .overlay {
            if style.skin.glass {
                edge.strokeBorder(LinearGradient(colors: [.white.opacity(0.40), p.ink.opacity(0.06), .white.opacity(0.23)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            } else {
                edge.strokeBorder(p.dark ? .white.opacity(0.19) : p.ink.opacity(0.12), lineWidth: 0.8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder func dog(_ height: CGFloat, width: CGFloat, pose: Pose? = nil) -> some View {
        if showDog {
            Group {
                if let pet = style.pet {
                    let expression = style.petPose ?? data.mood.petPose
                    Image(nsImage: PetArt.image(pet, pose: expression, large: true, age: age))
                        .resizable().scaledToFit().accessibilityLabel(pet.name)
                } else {
                    PoseArt(pose: style.fixedPose ?? pose ?? data.mood.pose, height: height, age: age)
                }
            }.frame(width: width, height: height)
                .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1.5)
        }
    }

    func heading(_ item: WidgetContent, label: String? = nil) -> some View {
        HStack(spacing: 5) {
            Image(systemName: item.icon).foregroundStyle(p.primary).accessibilityHidden(true)
            Text(label ?? item.label)
        }.font(.system(size: 12, weight: .bold))
    }

    func badge(_ text: String, warning: Bool = false) -> some View {
        let tint = warning ? p.alert : p.primary
        return Text(text).font(.system(size: 10, weight: .bold))
            .foregroundStyle(tint).padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint.opacity(p.dark ? 0.14 : 0.10), in: Capsule())
    }

    func key(_ title: String, _ value: String, _ color: Color, size: CGFloat = 12) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(p.muted)
            Spacer(minLength: 3)
            Text(value).font(p.number(size))
        }
    }

    var ramParts: [(Double, Color)] {
        guard let m = data.memory else { return [] }
        return [(Double(m.app) / Double(m.total), p.primary), (Double(m.wired) / Double(m.total), p.secondary),
                (Double(m.compressed) / Double(m.total), p.tertiary)]
    }

    func meter(_ item: WidgetContent, ticks: Int = 0) -> some View {
        let tint = data.warning(item) ? p.alert : item == selected ? p.primary : p.secondary
        return WidgetBar(parts: [(data.fraction(item) ?? 0, tint)], paint: p, ticks: ticks)
    }

    func mini(_ item: WidgetContent, size: CGFloat = 17) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
            Text(data.value(item)).font(p.number(size))
            meter(item).frame(height: 3).padding(.top, 2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var moodWarning: Bool { [.low, .pressure, .space, .busy].contains(data.mood) }

    // The summary gives the processor a time axis, memory a pressure indicator and storage a capacity axis.
    private var instruments: some View {
        Group {
            switch metric {
            case .summary: overview
            case .cpu: processor
            case .memory: ram
            case .disk: drive
            case .battery: energy
            case .network: traffic
            }
        }.padding(compact ? 13 : 16)
    }

    private var overview: some View {
        VStack(spacing: 9) {
            HStack(spacing: 4) {
                heading(.summary)
                Spacer(minLength: 3)
                badge(data.notice ?? data.mood.title, warning: moodWarning || data.notice != nil)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CPU").font(.caption.bold()).foregroundStyle(p.muted)
                    Text(data.value(.cpu)).font(p.number(compact ? 24 : 29))
                }
                WidgetPlot(series: data.series(.cpu), paint: p, tiny: true).frame(height: 42)
                if !compact { dog(48, width: 76) }
            }
            HStack(spacing: compact ? 6 : 9) {
                mini(.memory, size: compact ? 15 : 18)
                if !compact || !data.hasBattery { mini(.disk, size: compact ? 14 : 16) }
                if data.hasBattery { mini(.battery, size: compact ? 15 : 18) }
            }.padding(.horizontal, compact ? 8 : 11).padding(.vertical, 8)
                .background(p.card, in: RoundedRectangle(cornerRadius: p.corner))
        }
    }

    private var processor: some View {
        let history = data.series(.cpu)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading(.cpu)
                Spacer(minLength: 2)
                if !compact, let insight = data.comparison(.cpu) {
                    badge(insight.label, warning: insight.high)
                } else { Text(history.span).font(.caption.weight(.medium)).foregroundStyle(p.muted) }
            }
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(value).font(p.number(compact ? 29 : 39)).tracking(-1)
                    if !compact {
                        Text("최고 " + cpuPercent(history.samples.map(\.value).max()))
                            .font(.caption.weight(.semibold)).foregroundStyle(p.muted)
                    }
                }
                WidgetPlot(series: history, paint: p, tiny: compact).frame(maxWidth: .infinity)
            }.frame(maxHeight: .infinity)
            WidgetBar(parts: [(data.cpu?.user ?? 0, p.primary), (data.cpu?.system ?? 0, p.secondary)],
                      paint: p, ticks: compact ? 20 : 40).frame(height: 10)
            HStack(spacing: compact ? 10 : 20) {
                key("사용자", cpuPercent(data.cpu?.user), p.primary)
                key("시스템", cpuPercent(data.cpu?.system), p.secondary)
                if !compact { key("유휴", cpuPercent(data.cpu.map { 1 - $0.busy }), p.recess) }
            }.frame(height: 16)
        }
    }

    private var ram: some View {
        let m = data.memory
        return VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            HStack(spacing: 3) {
                heading(.memory)
                Spacer(minLength: 3)
                if !compact, let insight = data.comparison(.memory) {
                    badge(insight.label, warning: insight.high)
                }
                badge(data.pressure, warning: data.warning(.memory))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(p.number(compact ? 28 : 36)).tracking(-1)
                Text(compact ? memoryText(m?.used) : data.memoryCapacity)
                    .font(p.number(compact ? 12 : 15, .semibold)).foregroundStyle(p.muted)
                if !compact {
                    Spacer(minLength: 0)
                    WidgetPlot(series: data.series(.memory), paint: p, tiny: true).frame(width: 72, height: 26)
                }
            }
            WidgetBar(parts: ramParts, paint: p, ticks: p.pattern == .scan ? (compact ? 20 : 40) : 0)
                .frame(height: compact ? 10 : 14)
            let layout = compact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                key("앱", memoryText(m?.app), p.primary)
                key("고정", memoryText(m?.wired), p.secondary)
                key("압축", memoryText(m?.compressed), p.tertiary)
            }
            if !compact {
                HStack {
                    Text("스왑 " + memoryText(m?.swapUsed))
                    Spacer()
                    Text("사용 가능 " + memoryText(m?.available))
                }.font(.caption.weight(.medium)).foregroundStyle(p.muted)
            }
        }
    }

    private var drive: some View {
        let series = data.series(.disk)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading(.disk)
                Spacer(minLength: 2)
                badge(cpuPercent(data.fraction(.disk)), warning: data.warning(.disk))
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(value).font(p.number(compact ? 25 : 32)).tracking(-1)
                    Text(data.detail(.disk)).font(.caption.weight(.semibold)).foregroundStyle(p.muted)
                }
                if !compact { WidgetPlot(series: series, paint: p).frame(height: 54) }
            }
            meter(.disk, ticks: compact ? 20 : 40).frame(height: 15)
            HStack(spacing: 4) {
                Text(series.span)
                Spacer(minLength: 2)
                Text(series.change ?? "—").fontWeight(.bold)
            }.font(.caption).foregroundStyle(p.muted)
        }
    }

    private var energy: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                heading(.battery)
                Spacer(minLength: 2)
                if let battery = data.battery {
                    badge(battery.state.rawValue, warning: data.warning(.battery))
                }
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(value).font(p.number(compact ? 32 : 38)).tracking(-1)
                    Text(data.powerStatus).font(.caption.weight(.semibold)).foregroundStyle(p.muted)
                }
                if !compact { Spacer(minLength: 0); dog(57, width: 101) }
            }
            HStack(spacing: 3) {
                meter(.battery, ticks: compact ? 15 : 30)
                    .padding(5).overlay(RoundedRectangle(cornerRadius: 8).stroke(p.ink.opacity(0.46), lineWidth: 1.5))
                RoundedRectangle(cornerRadius: 2).fill(p.ink.opacity(0.46)).frame(width: 4, height: 12)
            }.frame(height: compact ? 28 : 34)
            if !compact, let watts = data.battery?.watts {
                Text(String(format: "배터리 전력 %.1f W", abs(watts))).font(.caption).foregroundStyle(p.muted)
            }
        }
    }

    var traffic: some View {
        let series = data.series(.network)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                heading(.network)
                Spacer(minLength: 1)
                Text(series.span).font(.caption).foregroundStyle(p.muted)
            }
            if compact {
                speed(true)
                WidgetPlot(series: series, paint: p)
                speed(false)
            } else {
                HStack(spacing: 18) {
                    speed(true)
                    Divider().frame(height: 34).overlay(p.recess)
                    speed(false)
                }
                WidgetPlot(series: series, paint: p)
            }
        }
    }

    func speed(_ down: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: down ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                .font(.system(size: compact ? 15 : 22)).foregroundStyle(down ? p.primary : p.secondary)
                .accessibilityLabel(down ? "다운로드" : "업로드")
            VStack(alignment: .leading, spacing: 1) {
                if !compact {
                    Text(down ? "다운로드" : "업로드").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
                }
                Text(down ? data.value(.network) : data.upstream).font(p.number(compact ? 15 : 18))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension WidgetContent {
    var icon: String {
        switch self {
        case .summary: return "desktopcomputer"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .battery: return "battery.100percent"
        case .network: return "arrow.up.arrow.down"
        }
    }
}
