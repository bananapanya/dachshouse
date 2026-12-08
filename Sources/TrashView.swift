import AppKit
import SwiftUI

struct TrashView: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: "휴지통", subtitle: "비워야 저장 공간이 늘어납니다. 되돌릴 파일은 Finder에서 꺼내세요.")
                Spacer()
                Button { NSWorkspace.shared.open(TrashBin.home) } label: { Label("Finder에서 열기", systemImage: "folder") }.buttonStyle(ActionStyle())
                Button { model.refreshTrash() } label: { Label("다시 검사", systemImage: "arrow.clockwise") }.buttonStyle(ActionStyle())
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(model.trash.summary ?? (model.trashBusy ? "확인 중" : "내용을 확인할 수 없음"))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    Spacer()
                    if model.emptying { ProgressView().controlSize(.small); Text("비우는 중…").font(.caption).foregroundStyle(.secondary) }
                    Button { model.confirmEmpty = true } label: { Label("휴지통 비우기", systemImage: "trash.slash") }
                        .buttonStyle(ActionStyle(primary: true)).disabled(!canEmpty).opacity(canEmpty ? 1 : 0.48)
                }
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.padding(14).panelStyle()
        }.padding(24)
    }
    private var canEmpty: Bool {
        if model.moving || model.trashBusy { return false }
        if case .ready(let items) = model.trash { return !items.isEmpty }
        return true
    }
    @ViewBuilder private var content: some View {
        switch model.trash {
        case .unknown: SniffingProgress(text: "휴지통을 살펴보는 중…")
        case .failed(let message): EmptyBlock(icon: "exclamationmark.triangle", title: "휴지통을 읽지 못했어요", message: message)
        case .denied:
            VStack(spacing: 4) {
                EmptyBlock(icon: "lock", title: "휴지통을 보려면 권한이 필요해요",
                           message: "시스템 설정의 ‘전체 디스크 접근 권한’에서 DachsHouse를 켜고 앱을 다시 실행하세요.\n목록에 없으면 + 버튼으로 추가하면 됩니다. 비우기는 이 권한 없이도 할 수 있어요.", pose: .peek)
                HStack {
                    Button("시스템 설정 열기") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(ActionStyle(primary: true))
                    Button("앱 위치 보기") { reveal(Bundle.main.bundleURL) }.buttonStyle(ActionStyle())
                }
            }
        case .ready(let items) where items.isEmpty:
            EmptyBlock(icon: "trash", title: "휴지통이 비어 있어요", message: "정리한 파일이 여기에 모입니다.", pose: .stretch)
        case .ready(let items):
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        HStack(spacing: 10) {
                            AppLogo(url: item.url, size: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.url.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                Text((item.added.map { "버린 날 " + dayTime($0) } ?? "버린 날 알 수 없음") + (item.id.hasPrefix("/Volumes/") ? "  ·  외장 디스크" : ""))
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Text(item.usage.text).font(.system(size: 13, weight: .semibold).monospacedDigit())
                            Button { reveal(item.url) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).help("Finder에서 보기")
                        }.padding(.vertical, 8)
                        Divider()
                    }
                }
            }
        }
    }
}
struct EmptyTrashSheet: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: "휴지통을 비울까요?", subtitle: model.trash.summary ?? "안에 든 파일을 확인하지 못한 상태예요.")
            Label("완전히 삭제되어 되돌릴 수 없습니다.", systemImage: "exclamationmark.triangle.fill").font(.callout.bold()).foregroundStyle(Ink.clay)
            Text("DachsHouse로 옮긴 것뿐 아니라 휴지통에 있는 모든 파일이 지워집니다. 연결된 외장 디스크와 iCloud Drive의 휴지통도 함께 비워질 수 있어요.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if model.trash.items.isEmpty {
                Text("먼저 Finder에서 내용을 확인하는 것이 좋아요.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.trash.items.prefix(5)) { item in
                        HStack { Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle); Spacer(); Text(item.usage.text).monospacedDigit() }
                    }
                    if model.trash.items.count > 5 { Text("외 \(model.trash.items.count - 5)개").foregroundStyle(.secondary) }
                }.font(.caption)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Finder에서 열기") { NSWorkspace.shared.open(TrashBin.home) }
                Spacer()
                Button("취소") { model.confirmEmpty = false }.keyboardShortcut(.defaultAction) // Return must never erase.
                Button("완전히 삭제", role: .destructive) { model.emptyTrash() }
            }
        }.padding(22).frame(width: 520, height: 360)
    }
}
