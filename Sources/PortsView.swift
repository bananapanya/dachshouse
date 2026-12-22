import AppKit
import SwiftUI

struct PortList: View {
    @ObservedObject var model: HouseModel
    let search: String
    @HouseState private var stopping: ListeningPort?

    private var rows: [ListeningPort] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return (model.ports ?? []).filter { row in
            text.isEmpty || String(row.port).hasPrefix(text) || row.name.localizedCaseInsensitiveContains(text) ||
            row.folder?.localizedCaseInsensitiveContains(text) == true
        }
    }

    var body: some View {
        let visible = rows
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        if visible.isEmpty {
                            Text(message).foregroundStyle(.secondary).padding(30)
                        }
                        ForEach(visible) { row in
                            line(row)
                            Divider().padding(.leading, 88)
                        }
                    } header: {
                        HStack(spacing: 14) {
                            Text("포트").frame(width: 58, alignment: .trailing)
                            Text("프로세스")
                            Spacer()
                            Text("접속 범위").frame(width: 110, alignment: .leading)
                            Color.clear.frame(width: 74, height: 1)
                        }.padding(.horizontal, 16).listHeader()
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 11)).panelStyle()
            HStack {
                Text("현재 계정의 프로세스가 연결을 기다리는 TCP 포트입니다. 앱이 연 포트는 앱을 종료하면 닫힙니다.")
                Spacer()
                if let date = model.portsDate { Text(dayTime(date) + " 확인").monospacedDigit() }
            }.font(.caption).foregroundStyle(.secondary)
        }
        .alert("\(stopping?.name ?? "")을(를) 종료할까요?", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
               presenting: stopping) { row in
            Button("취소", role: .cancel) {}
            Button("종료", role: .destructive) { model.stopPort(row) }
        } message: { row in
            Text("\(row.port)번 포트를 쓰는 프로세스(PID \(String(row.socket.pid)))에 종료를 요청합니다." + (row.folder.map { "\n실행 위치: " + shortPath(URL(fileURLWithPath: $0)) } ?? "") +
                 "\n\n저장하지 않은 작업은 사라질 수 있습니다.")
        }
    }

    private var message: String {
        if model.portsBusy && model.ports == nil { return "열린 포트 확인 중…" }
        guard let ports = model.ports else { return "열린 포트 확인 불가" }
        return ports.isEmpty ? "열린 포트 없음" : "검색 결과 없음"
    }

    private func line(_ row: ListeningPort) -> some View {
        HStack(spacing: 14) {
            Text(String(row.port)).font(.system(size: 14, weight: .semibold).monospacedDigit()).textSelection(.enabled)
                .frame(width: 58, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.name).font(.headline).lineLimit(1)
                    Text("PID " + String(row.socket.pid)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(shortPath(URL(fileURLWithPath: row.folder ?? row.path ?? "/"))).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(row.path ?? "")
            }
            Spacer(minLength: 8)
            Text(row.socket.exposed ? "다른 기기 가능" : "이 Mac만").font(.callout)
                .foregroundStyle(row.socket.exposed ? .primary : .secondary).frame(width: 110, alignment: .leading)
                .help(row.socket.exposed ? "모든 네트워크 연결에서 접속을 받습니다. 방화벽이 막을 수 있습니다." : "이 Mac 안에서만 접속할 수 있습니다.")
            HStack(spacing: 8) {
                if row.stoppable {
                    Button("종료…") { stopping = row }.controlSize(.small).disabled(model.portsBusy)
                }
                Menu {
                    Button("브라우저에서 열기") { NSWorkspace.shared.open(URL(string: "http://localhost:\(row.port)")!) }
                    Button("주소 복사") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("http://localhost:\(row.port)", forType: .string)
                    }
                    if let folder = row.folder { Button("실행 위치 열기") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) } }
                    if let path = row.path { Button("실행 파일 보기") { reveal(URL(fileURLWithPath: path)) } }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("\(row.port)번 포트 메뉴")
            }.frame(width: 74, alignment: .trailing)
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}
