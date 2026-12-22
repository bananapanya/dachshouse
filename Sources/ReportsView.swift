import AppKit
import SwiftUI

/// The error record tab of the diagnosis page.
struct ReportsView: View {
    @ObservedObject var model: HouseModel
    @HouseState private var open = Set<String>()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let list = model.reports {
                    let main = list.groups([.app, .mac]), other = list.groups([.other])
                    if list.deniedFolders > 0 || list.unreadable > 0 {
                        Label(missing(list), systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if list.reports.isEmpty {
                        EmptyBlock(icon: "checkmark.circle", title: "최근 \(ReportList.days)일 동안 읽은 오류 기록 없음",
                                   message: "앱이 예기치 않게 종료되거나 자원을 지나치게 쓰면 macOS가 보고서를 남깁니다.").panelStyle()
                    }
                    if !main.isEmpty { section("앱과 Mac", main) }
                    if !other.isEmpty { section("그 밖의 프로세스", other) }
                } else {
                    HStack { ProgressView().controlSize(.small); Text("macOS 보고서 확인 중…") }.padding(16)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            Text("macOS가 남긴 최근 \(ReportList.days)일의 보고서입니다. 앱이 계속 실행된 오류는 제외합니다.")
            Spacer()
            if let list = model.reports { Text(dayTime(list.date) + " 확인").monospacedDigit() }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private func missing(_ list: ReportList) -> String {
        [list.deniedFolders > 0 ? "읽을 수 없는 보고서 폴더가 있습니다. 시스템 보고서는 관리자 계정에서만 읽을 수 있습니다." : nil,
         list.unreadable > 0 ? "보고서 \(list.unreadable)개는 읽지 못했습니다." : nil].compactMap { $0 }.joined(separator: " ")
    }

    private func section(_ title: String, _ groups: [ReportGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: title, count: groups.count)
            VStack(spacing: 0) {
                ForEach(groups) { group in
                    if group.id != groups.first?.id { Divider().padding(.leading, 52) }
                    row(group)
                    if open.contains(group.id) { reports(group) }
                }
            }.panelStyle()
        }
    }

    private func row(_ group: ReportGroup) -> some View {
        Button {
            if open.remove(group.id) == nil { open.insert(group.id) }
        } label: {
            HStack(spacing: 12) {
                if let app = group.latest.app { AppLogo(url: app, size: 24) }
                else {
                    Image(systemName: group.latest.section == .mac ? "desktopcomputer" : group.latest.section == .app ? "app.dashed" : "terminal")
                        .foregroundStyle(.secondary).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.name).font(.headline).lineLimit(1)
                    Text(group.summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(dayTime(group.latest.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Image(systemName: open.contains(group.id) ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.secondary)
                    .frame(width: 12)
            }.padding(.horizontal, 16).padding(.vertical, 11).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(open.contains(group.id) ? "접기" : "보고서 목록 펼치기")
    }

    private func reports(_ group: ReportGroup) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(group.reports.prefix(10)) { report in
                HStack(spacing: 10) {
                    Text(dayTime(report.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 128, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.label)
                        let facts = [report.component, report.detail, report.launcher.map { $0 + "에서 실행" } ?? ""]
                            .compactMap { $0 }.filter { !$0.isEmpty }
                        if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer()
                    Button("보고서 열기") { NSWorkspace.shared.open(report.file) }.controlSize(.small)
                        .help("macOS 콘솔 앱에서 원본을 봅니다. 앱 개발자에게 문의할 때 보낼 수 있습니다.")
                }.font(.callout)
            }
            HStack {
                if group.reports.count > 10 { Text("최근 10건만 표시").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if let app = group.latest.app, !group.latest.bundle.isEmpty {
                    Button("앱 상세 보기") { model.appFocus = AppFocus(name: group.name, bundle: group.latest.bundle, url: app) }.controlSize(.small)
                }
            }
        }.padding(.leading, 52).padding(.trailing, 16).padding(.bottom, 13)
    }
}
