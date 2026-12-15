import SwiftUI

private struct NetworkCard: View {
    let download: Bool
    let compact: Bool
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        let key: KeyPath<TransferRate, Double> = download ? \.down : \.up
        let points = network.history.samples.map { ($0.date, $0[keyPath: key]) }
        let color = download ? Ink.download : Ink.upload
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageTitle(title: Page.network.rawValue, subtitle: "최근 2분 · 화면을 보는 동안 2초 간격")
                    Spacer()
                    Button("연결 품질") { model.care.section = .network; model.switchPage(.care) }.buttonStyle(ActionStyle())
                    if let date = network.history.samples.last?.date { MeasuredLabel(date: date, seconds: true) }
                }
                summary
                ForEach([true, false], id: \.self) { download in
                    NetworkCard(download: download, compact: false).cardStyle()
                }
                MenuItemCard(metric: .network, model: model)
                Text("로컬 통신 포함 · VPN 중복 집계 제외 · 접속 주소와 전송 내용은 수집하지 않습니다.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(26)
        }
            .background(WindowVisibility { network.display(.page, visible: $0) })
            .onDisappear { network.display(.page, visible: false) }
    }

    private var summary: some View {
        let rate = network.history.rate
        let samples = network.history.samples
        return HStack(spacing: 24) {
            stat("다운로드", "arrow.down.circle.fill", rate?.down, color: Ink.download)
            stat("업로드", "arrow.up.circle.fill", rate?.up, color: Ink.upload)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("최대 다운로드", value: TransferRate.text(samples.map(\.down).max()))
                LabeledContent("최대 업로드", value: TransferRate.text(samples.map(\.up).max()))
                LabeledContent("측정 대상", value: network.interfaces.isEmpty ? "확인 중…" : network.interfaces.joined(separator: " · "))
                    .lineLimit(1).help(network.interfaces.joined(separator: ", "))
            }.font(.callout.monospacedDigit()).frame(width: 230)
            PoseArt(pose: .stretch, height: 78)
        }.heroStyle(height: 120)
    }

    private func stat(_ title: String, _ symbol: String, _ value: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.headline)
            BigValue(value: TransferRate.text(value), size: 30)
            Capsule().fill(color).frame(width: 34, height: 4)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
