import AppKit
import SwiftUI

func openPrivacy(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
}
struct DiskAccessBlock: View {
    let title: String
    var note = ""
    var body: some View {
        VStack(spacing: 4) {
            EmptyBlock(icon: "lock", title: title,
                       message: "시스템 설정 › 전체 디스크 접근 권한에서 DachsHouse를 허용한 뒤 다시 실행하세요.\n목록에 없으면 + 버튼으로 추가하세요." + note, pose: .peek)
            HStack {
                Button("시스템 설정 열기") { openPrivacy("AllFiles") }.buttonStyle(ActionStyle(primary: true))
                Button("앱 위치 보기") { reveal(Bundle.main.bundleURL) }.buttonStyle(ActionStyle())
            }
        }
    }
}
struct PermissionsPanel: View {
    @ObservedObject var model: HouseModel
    /// Also true again once a move that was running when the page opened has finished.
    private var unread: Bool {
        guard case .unknown = model.permissions else { return false }
        return !model.moving && !model.permissionsBusy
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("외장 디스크를 연결한 뒤 다시 검사하세요. 경로로 표시된 항목은 시스템 설정에서 해제하세요.")
                .font(.caption).foregroundStyle(.secondary)
            if case .ready(_, true) = model.permissions {
                Label("일부 권한 기록을 읽을 수 없습니다.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Ink.clay)
            }
            let items = model.permissions.items
            if !items.isEmpty && !model.permissionsBusy {
                HStack {
                    Text("\(items.count)개 항목").font(.caption.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Button(items.contains { !$0.isPath && $0.caution != nil } ? "주의 항목 빼고 모두 선택/해제" : "모두 선택/해제") { model.togglePermissions() }
                        .font(.caption).disabled(model.moving || !items.contains(where: \.bulk))
                }
            }
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("\(model.checkedPermissions.count)개 선택").font(.caption.monospacedDigit())
                Spacer()
                let ready = !model.checkedPermissions.isEmpty && !model.moving && !model.permissionsBusy
                Button { model.confirmPermissions = true } label: { Label("권한 지우기", systemImage: "hand.raised.slash") }
                    .buttonStyle(ActionStyle(primary: true)).disabled(!ready)
            }
        }.task(id: unread) { if unread { model.refreshPermissions() } }
    }
    @ViewBuilder private var content: some View {
        if model.permissionsBusy {
            SniffingProgress(text: model.moving ? "권한을 지우는 중…" : "권한 기록을 살펴보는 중…")
        } else {
            switch model.permissions {
            case .unknown: Color.clear
            case .denied: DiskAccessBlock(title: "전체 디스크 접근 권한 필요")
            case .failed(let message): EmptyBlock(icon: "exclamationmark.triangle", title: "권한 기록 읽기 실패", message: message)
            case .ready(let items, _) where items.isEmpty:
                EmptyBlock(icon: "hand.raised", title: "남은 권한 없음", pose: .stretch)
            case .ready(let items, _):
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(items) { item in PermissionRow(model: model, item: item); Divider() } }
                }
            }
        }
    }
}
struct PermissionRow: View {
    @ObservedObject var model: HouseModel
    let item: StalePermission
    var body: some View {
        HStack(spacing: 9) {
            Toggle("", isOn: Binding(get: { model.checkedPermissions.contains(item.id) }, set: { on in
                if on { model.checkedPermissions.insert(item.id) } else { model.checkedPermissions.remove(item.id) }
            })).labelsHidden().toggleStyle(.checkbox).disabled(item.isPath || model.moving)
                .accessibilityLabel(item.client + " 선택")
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(item.client).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(item.client)
                    if let caution = item.caution {
                        Label(caution, systemImage: "exclamationmark.triangle").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.clay).fixedSize()
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(item.panes) { pane in
                            Button { openPrivacy(pane.pane) } label: {
                                Text(pane.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.accent)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(Ink.active, in: Capsule())
                            }.buttonStyle(.plain).help("시스템 설정의 ‘\(pane.label)’ 열기")
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            if item.isPath { Label("시스템 설정에서", systemImage: "gearshape").font(.caption2).foregroundStyle(.secondary).fixedSize() }
        }.padding(.vertical, 8)
    }
}
struct PermissionSheet: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        let clients = model.checkedPermissions.sorted()
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: "권한을 지울까요?", subtitle: "선택한 앱 \(clients.count)개")
            Label("되돌릴 수 없습니다. 재설치하면 권한을 다시 허용해야 합니다.", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.bold()).foregroundStyle(Ink.clay)
            Text("각 앱의 카메라, 파일, 손쉬운 사용 등 모든 권한을 macOS에서 초기화합니다.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) { ForEach(clients, id: \.self) { Text($0).textSelection(.enabled) } }
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("취소") { model.confirmPermissions = false }.keyboardShortcut(.defaultAction) // Return must never erase.
                Button("권한 지우기", role: .destructive) { model.clearPermissions(clients) }
            }
        }.padding(22).frame(width: 520, height: 360)
    }
}
struct PermissionToggle: View {
    let app: MacApp
    @Binding var on: Bool
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name + "의 권한도 초기화").font(.callout)
                Text("카메라, 파일, 손쉬운 사용 등 모든 권한을 초기화합니다. 앱을 복원해도 권한은 복구되지 않습니다.").font(.caption).foregroundStyle(.secondary)
            }
        }.toggleStyle(.checkbox)
    }
}
