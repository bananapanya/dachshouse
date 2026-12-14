import SwiftUI

struct TrendLine: View {
    let points: [(Date, Double)]
    let color: Color
    let duration: Double
    let gap: Double
    var floor: Double = 1
    var breaks = Set<Date>()

    static func cpu(_ samples: [AppCPU.Point], interval: Int) -> Self {
        Self(points: samples.map { ($0.date, $0.fraction) }, color: Ink.colors[2], duration: 300,
             gap: Double(interval) * 2.5, breaks: Set(samples.filter(\.startsSegment).map(\.date)))
    }

    var body: some View {
        Canvas { context, size in
            guard let end = points.last?.0 else { return }
            let peak = max(floor, points.map(\.1).max() ?? 0)
            let span = max(1, min(duration, end.timeIntervalSince(points[0].0)))
            var line = Path(), last: Date?
            for (date, value) in points {
                let x = 3 + (size.width - 6) * (1 - end.timeIntervalSince(date) / span)
                let y = 3 + (size.height - 6) * (1 - value / peak)
                let position = CGPoint(x: x, y: y)
                if let last, date.timeIntervalSince(last) <= gap && !breaks.contains(date) { line.addLine(to: position) }
                else { line.move(to: position) }
                context.fill(Path(ellipseIn: CGRect(x: x-1.6, y: y-1.6, width: 3.2, height: 3.2)), with: .color(color))
                last = date
            }
            context.stroke(line, with: .color(color), style: .init(lineWidth: 2, lineJoin: .round))
        }.background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
    }
}

private struct NetworkCard: View {
    let download: Bool
    let compact: Bool
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        let key: KeyPath<TransferRate, Double> = download ? \.down : \.up
        let points = network.history.samples.map { ($0.date, $0[keyPath: key]) }
        let color = download ? Ink.colors[0] : Ink.colors[2]
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(download ? "다운로드" : "업로드", systemImage: download ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                    .font(.headline)
                Spacer()
                Text(TransferRate.text(network.history.rate?[keyPath: key]))
                    .font(.system(size: compact ? 16 : 23, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            TrendLine(points: points, color: color, duration: 120, gap: 8,
                      breaks: Set(network.history.samples.filter(\.startsSegment).map(\.date)))
                .frame(height: compact ? 36 : 78)
            if !compact {
                HStack {
                    if let start = points.first?.0 { Text(start.formatted(.dateTime.hour().minute().second())) }
                    Spacer()
                    Text("최대 " + TransferRate.text(points.map(\.1).max()))
                    Spacer()
                    if let end = points.last?.0 { Text(end.formatted(.dateTime.hour().minute().second())) }
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

struct NetworkMenu: View {
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        VStack(spacing: 11) {
            NetworkCard(download: true, compact: true)
            NetworkCard(download: false, compact: true)
            if network.history.rate == nil {
                Text(network.interfaces.isEmpty ? "네트워크 연결 확인 중…" : "전송 속도 측정 중…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .background(WindowVisibility { network.display(.popup, visible: $0) })
        .onDisappear { network.display(.popup, visible: false) }
    }
}

struct NetworkView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: "네트워크", subtitle: "최근 2분 · 화면을 보는 동안 2초 간격")
                Spacer()
                Button("연결 품질") { model.care.section = .network; model.switchPage(.care) }.buttonStyle(ActionStyle())
                Toggle("메뉴 막대 표시", isOn: $network.menuInserted).toggleStyle(.switch)
            }
            ForEach([true, false], id: \.self) { download in
                NetworkCard(download: download, compact: false).padding(16).panelStyle()
            }
            if network.interfaces.isEmpty {
                Label("네트워크 연결 확인 중…", systemImage: "network")
            } else {
                Label("측정 대상  " + network.interfaces.joined(separator: " · "), systemImage: "network")
                    .lineLimit(2)
            }
            Text("로컬 통신 포함 · VPN 중복 집계 제외 · 접속 주소와 전송 내용은 수집하지 않습니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(26)
            .background(WindowVisibility { network.display(.page, visible: $0) })
            .onDisappear { network.display(.page, visible: false) }
    }
}
