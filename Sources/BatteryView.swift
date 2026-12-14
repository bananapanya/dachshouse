import AppKit
import SwiftUI

private let batterySettings = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!

struct BatteryView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var monitor: BatteryMonitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageTitle(title: "배터리", subtitle: "배터리 성능을 확인하고 충전 한도와 잔량 알림을 설정하세요.")
                    Spacer()
                    if let date = monitor.reading?.date {
                        Label(date.formatted(.dateTime.hour().minute()), systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { monitor.refresh(health: true) } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                        .buttonStyle(ActionStyle()).disabled(monitor.refreshing || monitor.setting != nil)
                }
                if let sample = monitor.reading {
                    BatterySummary(sample: sample)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("충전 한도", systemImage: "bolt.circle").font(.headline)
                            Spacer()
                            Link(destination: batterySettings) { Label("시스템 배터리 설정", systemImage: "arrow.up.right") }
                                .font(.callout)
                        }
                        LimitControls()
                        if let limit = monitor.limit {
                            Text((sample.level ?? 0) > limit.current
                                 ? "현재 잔량이 한도보다 높아요. 배터리를 사용하면 잔량이 자연스럽게 줄어듭니다."
                                 : "선택한 한도는 앱을 종료해도 유지돼요. 100%로 설정하면 충전 한도를 해제할 수 있어요.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(17).panelStyle()
                    PowerDetails(sample: sample)
                    BatteryUsagePanel(usage: BatteryUsage(points: monitor.points, events: model.events, now: sample.date)) {
                        model.backgroundTab = .sleep
                        model.switchPage(.background)
                    }
                    BatteryTrend(points: monitor.points, now: sample.date)
                    preferences
                } else if monitor.refreshing {
                    ProgressView("배터리 확인 중…").frame(maxWidth: .infinity).padding(40)
                } else if monitor.hasBattery {
                    EmptyBlock(icon: "battery.0percent", title: "배터리 정보를 읽지 못했어요",
                               message: "잠시 후 다시 확인할게요. 새로 고침을 눌러 다시 시도할 수도 있어요.", pose: .listen)
                        .panelStyle()
                    preferences
                } else {
                    EmptyBlock(icon: "battery.0percent", title: "내장 배터리를 찾지 못했어요",
                               message: "Mac 노트북에서 사용할 수 있어요. 배터리가 있다면 새로 고침을 눌러 보세요.", pose: .listen)
                        .panelStyle()
                }
            }.padding(26)
        }.onAppear { monitor.refresh() }
    }
    private var preferences: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("메뉴 막대", systemImage: "menubar.rectangle").font(.headline)
                Spacer()
                Toggle("배터리 아이콘", isOn: $monitor.showMenu)
                Toggle("잔량(%)", isOn: $monitor.showPercentage).disabled(!monitor.showMenu)
            }.toggleStyle(.switch).controlSize(.small)
            Divider()
            HStack {
                Label("잔량 알림", systemImage: "bell").font(.headline)
                Spacer()
                alertPicker(.low, title: "배터리 사용 중", levels: [10, 15, 20, 25, 30])
                alertPicker(.high, title: "충전 중", levels: [60, 70, 75, 80, 85, 90, 95, 100])
            }
            Text("앱이 실행 중일 때 선택한 잔량을 지나면 알려 드려요. 알림은 충전을 멈추지 않아요.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = monitor.alertError { Text(error).foregroundStyle(Ink.clay).font(.caption) }
        }.padding(17).panelStyle()
    }
    private func alertPicker(_ alert: BatteryAlert, title: String, levels: [Int]) -> some View {
        Picker(title, selection: Binding(get: { alert == .low ? monitor.lowAlert : monitor.highAlert },
                                         set: { level in Task { await monitor.setAlert(alert, level: level) } })) {
            Text("끔").tag(0)
            ForEach(levels, id: \.self) { Text("\($0)% " + (alert == .low ? "이하" : "이상")).tag($0) }
        }.fixedSize()
    }
}

private struct BatterySummary: View {
    let sample: BatteryReading
    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Label(sample.state.rawValue, systemImage: sample.symbol).font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(sample.levelText).font(.system(size: 46, weight: .semibold, design: .rounded)).tracking(-1.6)
                    if let estimate = sample.estimate { Text(estimate).font(.callout) }
                }
                if let level = sample.level {
                    GeometryReader { geo in
                        Capsule().fill(Color.primary.opacity(0.12)).overlay(alignment: .leading) {
                            Capsule().fill(level <= 20 ? Ink.clay : Ink.accent)
                                .frame(width: geo.size.width * CGFloat(level) / 100)
                        }
                    }.frame(height: 7).accessibilityHidden(true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            PoseArt(pose: .stretch, height: 89)
            Divider()
            VStack(spacing: 12) {
                healthRow("배터리 상태", sample.health.status.rawValue, warning: sample.health.status == .service)
                healthRow("성능 최대치", sample.health.capacity.map { "\($0)%" } ?? "—")
                healthRow("충전 사이클", sample.health.cycles.map { "\($0)회" } ?? "—")
            }.font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 178)
        }.padding(.horizontal, 22).padding(.vertical, 19).foregroundStyle(Ink.heroText)
            .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16))
    }
    private func healthRow(_ title: String, _ value: String, warning: Bool = false) -> some View {
        HStack {
            Text(title).fontWeight(.regular)
            Spacer()
            Text(value).foregroundStyle(warning ? Ink.clay : Ink.heroText)
        }.accessibilityElement(children: .combine)
    }
}

private struct LimitControls: View {
    @EnvironmentObject private var monitor: BatteryMonitor
    var body: some View {
        if let limit = monitor.limit {
            HStack(spacing: 5) {
                ForEach(limit.options, id: \.self) { value in
                    let selected = limit.current == value
                    Button { monitor.setLimit(value) } label: {
                        Text("\(value)%").font(.system(size: 13, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(selected ? Ink.paper : Ink.accent)
                            .background(selected ? Ink.accent : Ink.active, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).disabled(monitor.setting != nil || monitor.refreshing)
                        .accessibilityLabel("충전 한도 \(value)%").accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        } else {
            Text("이 Mac에서 충전 한도를 읽을 수 없어요. Apple Silicon이 탑재된 Mac과 macOS 26.4 이상이 필요합니다.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let target = monitor.setting {
            Text("\(target)% 적용 확인 중…").font(.caption).foregroundStyle(.secondary)
        } else if let error = monitor.limitError {
            Text(error).font(.caption).foregroundStyle(Ink.clay).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PowerDetails: View {
    let sample: BatteryReading
    var body: some View {
        HStack(spacing: 16) {
            metric("전원 어댑터", sample.state == .discharging ? "연결 안 됨" : sample.adapterWatts.map { "\($0) W" } ?? "—")
            Divider()
            metric((sample.watts ?? 0) < 0 ? "방전 전력" : "배터리 전력", sample.watts.map { String(format: "%.1f W", abs($0)) } ?? "—")
            Divider()
            metric("전압", sample.voltage.map { String(format: "%.2f V", $0) } ?? "—")
            if let temp = sample.temperature {
                Divider()
                metric("온도", String(format: "%.1f °C", temp))
            }
            Divider()
            metric("저전력 모드", sample.lowPower ? "켬" : "끔")
        }.padding(17).panelStyle()
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct BatteryUsagePanel: View {
    let usage: BatteryUsage
    let openSleep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("최근 24시간 배터리 소모", systemImage: "chart.bar.xaxis").font(.headline)
                Spacer()
                Button(action: openSleep) { Label("잠자기 기록", systemImage: "arrow.right") }
                    .buttonStyle(ActionStyle())
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("배터리로 사용한 최근 구간").font(.callout.weight(.medium))
                    if let window = usage.latest {
                        value(rate(window.rate) + "%p/시간")
                        interval(window.start.date, window.end.date, window.start.level, window.end.level)
                        if let typical = usage.typical {
                            let delta = (window.rate * 10).rounded() - (typical * 10).rounded()
                            let change = delta == 0 ? "비슷해요" : rate(abs(delta) / 10) + "%p/시간 " + (delta > 0 ? "빠름" : "느림")
                            Text("앞선 \(usage.comparisonCount)개 구간 중앙값 \(rate(typical))%p/시간 대비 " + change)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("앞선 구간이 3개 이상이면 소모 속도를 비교해요.").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("전원 연결이나 잠자기 없이 30분 이상 측정하면 시간당 잔량 감소를 보여 줘요.")
                            .foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("마지막 잠자기 전후").font(.callout.weight(.medium))
                    if let sleep = usage.sleep {
                        if let start = sleep.start, start < sleep.date, let a = sleep.before, let b = sleep.after,
                           (0...100).contains(a), (0...100).contains(b) {
                            value(a == b ? "변화 없음" : "\(abs(b - a))%p " + (b < a ? "감소" : "증가"))
                            interval(start, sleep.date, a, b)
                        } else {
                            Text("잠자기 전후의 잔량을 비교할 수 없어요.").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("잠자기에서 돌아오면 전후 잔량을 비교해요.").foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
            Text("Mac 전체의 잔량 변화예요. 잠자기 중 전원 연결 여부나 앱별 소모량은 알 수 없어요.")
                .foregroundStyle(.secondary)
        }.font(.caption).padding(17).panelStyle()
    }

    private func rate(_ value: Double) -> String { String(format: "%.1f", value) }
    private func value(_ text: String) -> some View {
        Text(text).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Ink.accent)
    }
    private func interval(_ start: Date, _ end: Date, _ before: Int, _ after: Int) -> some View {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        let duration = minutes < 1 ? "1분 미만" : (minutes >= 60 ? "\(minutes / 60)시간 " : "") + "\(minutes % 60)분"
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(before)% → \(after)%  ·  \(duration)").monospacedDigit()
            Text(dayTime(start) + " – " + dayTime(end)).foregroundStyle(.secondary)
        }
    }
}

private struct BatteryTrend: View {
    let points: [BatteryPoint]
    let now: Date
    private var minutes: Int {
        guard points.count > 1, let first = points.first else { return 1440 }
        let duration = now.timeIntervalSince(first.date)
        return duration <= 3600 ? 60 : duration <= 21600 ? 360 : 1440
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("최근 \(minutes / 60)시간 잔량", systemImage: "chart.xyaxis.line").font(.headline).foregroundStyle(.primary)
                Spacer()
                if points.count > 1 {
                    key("배터리 사용", color: Ink.accent)
                    key("전원 연결", color: Ink.colors[2])
                }
            }
            if points.count < 2 {
                Text("잔량을 5분마다 기록해요. 두 번째 기록부터 그래프가 나타납니다.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing) { Text("100%"); Spacer(); Text("50%"); Spacer(); Text("0%") }
                    Canvas { context, size in
                        for fraction in [0.0, 0.5, 1.0] {
                            var grid = Path()
                            let y = 6 + (size.height - 12) * fraction
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            context.stroke(grid, with: .color(.secondary.opacity(0.25)), style: StrokeStyle(dash: [3, 4]))
                        }
                        var previous: (BatteryPoint, CGPoint)?
                        for point in points {
                            let x = 3 + (size.width - 6) * (1 - now.timeIntervalSince(point.date) / Double(minutes * 60))
                            let y = 6 + (size.height - 12) * (1 - CGFloat(point.level) / 100)
                            let position = CGPoint(x: x, y: y)
                            let color = point.connected ? Ink.colors[2] : Ink.accent
                            if let (last, from) = previous, let connected = last.connection(until: point) {
                                var line = Path()
                                line.move(to: from)
                                line.addLine(to: position)
                                context.stroke(line, with: .color(connected ? Ink.colors[2] : Ink.accent), lineWidth: 2)
                            }
                            context.fill(Path(ellipseIn: CGRect(x: x-1.5, y: y-1.5, width: 3, height: 3)), with: .color(color))
                            previous = (point, position)
                        }
                    }.accessibilityHidden(true)
                }.frame(height: 76)
                HStack {
                    ForEach(0..<4) { index in
                        let offset = minutes * (4 - index) / 4
                        Text(offset % 60 == 0 ? "\(offset / 60)시간 전" : "\(offset)분 전")
                        Spacer()
                    }
                    Text("지금")
                }.padding(.leading, 36)
            }
        }.font(.caption).foregroundStyle(.secondary).padding(17).panelStyle()
    }
    private func key(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7); Text(text) }
    }
}

struct BatteryMenu: View {
    @EnvironmentObject private var monitor: BatteryMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sample = monitor.reading {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(sample.levelText, systemImage: sample.symbol)
                            .font(.system(size: 25, weight: .bold, design: .rounded)).foregroundStyle(Ink.heroText)
                        Text(sample.state.rawValue).font(.headline)
                        if let time = sample.estimate { Text(time).font(.caption) }
                    }
                    Spacer()
                    PoseArt(pose: .peek, height: 60)
                }
                HStack {
                    Text("상태  " + sample.health.status.rawValue)
                    Spacer()
                    if let capacity = sample.health.capacity { Text("성능 최대치  \(capacity)%") }
                }.font(.callout).foregroundStyle(.secondary)
                Divider()
                HStack {
                    Text("충전 한도").font(.headline)
                    Spacer()
                    Link("시스템 설정", destination: batterySettings).font(.callout)
                }
                LimitControls()
            } else {
                Text("배터리 상태 확인 불가").font(.headline)
            }
        }.onAppear { monitor.refresh() }
    }
}
