import SwiftUI

private struct NetworkCard: View {
    let download: Bool
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        let key: KeyPath<TransferRate, Double> = download ? \.down : \.up
        let points = network.history.samples.map { ($0.date, $0[keyPath: key]) }
        let color = download ? Ink.download : Ink.upload
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(download ? "다운로드" : "업로드").font(.headline)
                Spacer()
                Text(TransferRate.text(network.history.rate?[keyPath: key]))
                    .font(.system(size: 16, weight: .semibold)).monospacedDigit()
            }
            TrendLine(points: points, color: color, duration: 120, gap: 8,
                      breaks: Set(network.history.samples.filter(\.startsSegment).map(\.date)))
                .frame(height: 36)
        }
    }
}

struct NetworkMenu: View {
    @EnvironmentObject private var network: NetworkMonitor
    var body: some View {
        VStack(spacing: 11) {
            NetworkCard(download: true)
            NetworkCard(download: false)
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
                    PageTitle(title: Page.network.rawValue)
                    Spacer()
                    Button("연결 품질") { model.care.section = .network; model.switchPage(.care) }.buttonStyle(ActionStyle())
                }
                HStack(spacing: 24) {
                    direction("다운로드", \.down, color: Ink.download)
                    Divider()
                    direction("업로드", \.up, color: Ink.upload)
                }.heroStyle(height: 156)
                    .help(network.interfaces.isEmpty ? "네트워크 연결 확인 중" : "측정 대상 " + network.interfaces.joined(separator: ", "))
                AppTrafficList { model.appFocus = $0 }
                MenuItemCard(metric: .network, model: model)
            }.padding(26)
        }
            .background(WindowVisibility { network.display(.page, visible: $0) })
            .onDisappear { network.display(.page, visible: false) }
    }

    private func direction(_ title: String, _ key: KeyPath<TransferRate, Double>, color: Color) -> some View {
        let samples = network.history.samples
        let points = samples.map { ($0.date, $0[keyPath: key]) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Text("최대 " + TransferRate.text(points.map(\.1).max())).font(.caption.monospacedDigit())
            }
            BigValue(value: TransferRate.text(network.history.rate?[keyPath: key]), size: 28)
            TrendLine(points: points, color: color, duration: 120, gap: 8,
                      breaks: Set(samples.filter(\.startsSegment).map(\.date)))
            HStack {
                if let first = points.first?.0, let last = points.last?.0, points.count > 1 {
                    Text("\(Int(last.timeIntervalSince(first)))초 전")
                    Spacer()
                    Text("지금")
                } else { Text("측정 중…") }
            }.font(.caption.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What each app sent and received since this page was opened.
private struct AppTrafficList: View {
    let open: (AppFocus) -> Void
    @EnvironmentObject private var network: NetworkMonitor
    @HouseState private var all = false
    var body: some View {
        let rows = network.apps.rows
        let shown = all ? rows : Array(rows.prefix(8))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(title: "앱별 전송량")
                if let since = network.apps.since {
                    Text(dayTime(since) + "부터").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                if network.apps.failed && !rows.isEmpty { Text("최근 측정 실패").font(.callout).foregroundStyle(Ink.clay) }
                Spacer()
                if !rows.isEmpty { Button("다시 세기") { network.resetApps() }.buttonStyle(.plain).foregroundStyle(Ink.accent) }
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("앱")
                    Spacer()
                    Text("다운로드").frame(width: 92, alignment: .trailing)
                    Text("업로드").frame(width: 92, alignment: .trailing)
                    Text("합계").frame(width: 92, alignment: .trailing)
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 29)
                Divider()
                if rows.isEmpty {
                    Text(network.apps.failed ? "앱별 전송량 확인 불가" : network.apps.since == nil ? "측정 중…" : "아직 데이터를 주고받은 앱이 없습니다.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(20)
                }
                ForEach(shown) { row in
                    if row.id != shown.first?.id { Divider().padding(.leading, 50) }
                    line(row)
                }
            }.panelStyle()
            HStack(alignment: .top) {
                Text("이 화면을 보는 동안만 셉니다. 접속 주소와 내용은 표시하거나 저장하지 않습니다. 측정 사이에 끊긴 연결의 마지막 전송은 빠질 수 있습니다.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if rows.count > 8 { Button(all ? "접기" : "\(rows.count)개 모두 보기") { all.toggle() }.buttonStyle(.plain).foregroundStyle(Ink.accent) }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func line(_ row: AppTraffic.Row) -> some View {
        let content = HStack(spacing: 12) {
            if let url = row.owner.url { AppLogo(url: url, size: 22) }
            else { Image(systemName: "gearshape").foregroundStyle(.secondary).frame(width: 22) }
            Text(row.owner.name).font(.system(size: 13, weight: .medium)).truncationMode(.middle)
            Spacer()
            Text(speed(row.down)).frame(width: 92, alignment: .trailing).foregroundStyle(row.down > 0 ? .primary : .secondary)
            Text(speed(row.up)).frame(width: 92, alignment: .trailing).foregroundStyle(row.up > 0 ? .primary : .secondary)
            Text(diskText(Int64(row.total))).fontWeight(.semibold).frame(width: 92, alignment: .trailing)
                .help("받음 " + diskText(Int64(row.received)) + " · 보냄 " + diskText(Int64(row.sent)))
        }.font(.callout.monospacedDigit()).lineLimit(1).padding(.horizontal, 16).frame(height: 36).contentShape(Rectangle())
        if let focus = row.owner.focus {
            Button { open(focus) } label: { content }.buttonStyle(.plain).help(row.owner.name + " 메모리와 디스크 사용량 보기")
        } else { content }
    }
    private func speed(_ value: Double) -> String { value > 0 ? TransferRate.text(value) : "—" }
}
