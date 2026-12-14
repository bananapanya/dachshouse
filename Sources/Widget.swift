import SwiftUI
import Combine

extension WidgetSkin {
    var ink: Color {
        switch self {
        case .grove: return Color(red: 0.09, green: 0.24, blue: 0.16)
        case .bloom: return Color(red: 0.36, green: 0.10, blue: 0.19)
        case .cream, .coast: return Color(red: 0.27, green: 0.13, blue: 0.06)
        default: return .white
        }
    }

    private static let images: [WidgetSkin: NSImage] = {
        var images = [WidgetSkin: NSImage]()
        for skin in WidgetSkin.allCases {
            if let url = Bundle.main.url(forResource: "Skin-" + skin.rawValue, withExtension: "jpg") {
                images[skin] = NSImage(contentsOf: url)
            }
        }
        return images
    }()

    @ViewBuilder var backdrop: some View {
        if let art = Self.images[self] {
            GeometryReader { proxy in
                Image(nsImage: art).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing).clipped()
            }
        } else {
            let tones: [Color] = switch self {
            case .cream: [Color(red: 1, green: 0.97, blue: 0.9), Color(red: 0.95, green: 0.83, blue: 0.65)]
            case .walnut: [Ink.walnut, Color(red: 0.20, green: 0.12, blue: 0.09)]
            default: [Color(white: 0.22), Color(white: 0.06)]
            }
            LinearGradient(colors: tones, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct WidgetCard: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor
    private var style: WidgetOptions { model.widget }
    private var mood: DachsMood { model.mood(memory: memory, battery: battery) }

    var body: some View {
        let compact = style.compact
        ZStack(alignment: .bottomTrailing) {
            style.skin.backdrop
            if compact {
                LinearGradient(colors: [style.skin.dark ? .black.opacity(0.4) : .white.opacity(0.62), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            PoseArt(pose: style.fixedPose ?? mood.pose, height: compact ? 66 : 89)
                .frame(width: compact ? 110 : 146)
                .shadow(color: .black.opacity(0.14), radius: 3, y: 3)
                .padding(.bottom, compact ? 11 : 15).padding(.trailing, compact ? 7 : 10)
            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                Label(style.content.label, systemImage: style.content == .cpu ? "cpu" : style.content.page.symbol)
                    .font(.system(size: 13, weight: .bold, design: .rounded)).lineLimit(1)
                if style.content == .summary {
                    if compact {
                        HStack(spacing: 14) {
                            smallValue("CPU", cpuPercent(memory.cpu?.busy))
                            smallValue("메모리", MemoryMenuValue.percent.text(memory.reading))
                        }
                        Text(mood.title).font(.system(size: 11, weight: .semibold))
                    } else {
                        VStack(spacing: 7) {
                            metric("CPU", cpuPercent(memory.cpu?.busy))
                            metric("메모리", MemoryMenuValue.percent.text(memory.reading))
                            metric("여유 공간", DiskMenuValue.free.text(model.disk))
                            if battery.hasBattery { metric("배터리", battery.reading?.levelText ?? "—") }
                        }
                    }
                } else { single }
                Spacer(minLength: 0)
            }.frame(width: compact ? 148 : 152, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(compact ? 14 : 18)
                .monospacedDigit().foregroundStyle(style.skin.ink)
        }.frame(width: style.width, height: style.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.19)))
            .accessibilityElement(children: .combine)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 3)
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded))
        }.lineLimit(1).minimumScaleFactor(0.7)
    }

    private func smallValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10, weight: .semibold))
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded))
        }
    }
    private var reading: (String, String, Double?) {
        switch style.content {
        case .cpu: return (cpuPercent(memory.cpu?.busy), mood.title, memory.cpu?.busy)
        case .memory:
            return (MemoryMenuValue.percent.text(memory.reading), memoryText(memory.reading?.used) + " 사용 중",
                    memory.reading.map { Double($0.used) / Double($0.total) })
        case .disk:
            return (DiskMenuValue.free.text(model.disk), "전체 " + (model.disk.map { diskText($0.total) } ?? "—"),
                    model.disk.flatMap { $0.total > 0 ? Double($0.free) / Double($0.total) : nil })
        case .battery:
            return (battery.reading?.levelText ?? "—", battery.reading?.state.rawValue ?? "배터리 확인 불가",
                    battery.reading?.level.map { Double($0) / 100 })
        case .network:
            let rate = network.history.rate
            return ("↓" + TransferRate.text(rate?.down), "↑ " + TransferRate.text(rate?.up), nil)
        case .summary: return ("", "", nil)
        }
    }

    private var single: some View {
        let value = reading
        return VStack(alignment: .leading, spacing: 7) {
            Text(value.0).font(.system(size: style.compact ? 26 : 32, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.49)
            Text(value.1).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            if !style.compact {
                if style.content == .network {
                    let rates = network.history.samples
                    TrendLine(points: rates.map { ($0.date, $0.down) }, color: style.skin.ink,
                              duration: 120, gap: 8, breaks: Set(rates.filter(\.startsSegment).map(\.date))).frame(height: 31)
                } else if let fraction = value.2 {
                    Meter(fraction: fraction, color: style.skin.ink).padding(.top, 6)
                }
            }
        }
    }
}

struct WidgetEditor: View {
    @ObservedObject var model: HouseModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("닥스 위젯").font(.title2.bold())
                Spacer()
                Toggle("위젯 표시", isOn: $model.widget.enabled).toggleStyle(.switch)
            }
            HStack(spacing: 20) {
                WidgetCard(model: model).shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                    .frame(width: 352)
                VStack(alignment: .leading, spacing: 12) {
                    Picker("크기", selection: $model.widget.compact) {
                        Text("작게").tag(true)
                        Text("넓게").tag(false)
                    }.labelsHidden().pickerStyle(.segmented)
                    Picker("정보", selection: $model.widget.content) {
                        ForEach(WidgetContent.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("포즈", selection: $model.widget.fixedPose) {
                        Text("상태에 맞게").tag(Pose?.none)
                        ForEach(Pose.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Toggle("항상 위에 표시", isOn: $model.widget.floating)
                }.frame(maxWidth: .infinity)
            }
            Text("위젯 스킨").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 11), count: 4), spacing: 12) {
                ForEach(WidgetSkin.allCases, id: \.self) { skin in
                    Button { model.widget.skin = skin } label: {
                        ZStack(alignment: .bottomLeading) {
                            skin.backdrop
                            Text(skin.title).font(.callout.bold()).foregroundStyle(skin.ink)
                                .padding(.horizontal, 10).padding(.vertical, 14)
                            if skin == model.widget.skin {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(skin.ink).padding(8)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            }
                        }.frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(skin == model.widget.skin ? Ink.accent : .clear, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text("앱 실행 중에 표시돼요. 드래그해 옮기고, 두 번 누르면 해당 화면이 열려요.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("완료") { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 640).background(Ink.paper).tint(Ink.accent)
    }
}
