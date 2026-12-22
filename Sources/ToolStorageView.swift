import AppKit
import SwiftUI

/// Sizes only. There is no selection here, and nothing on this list can reach the review sheet.
struct ToolStoragePanel: View {
    let storage: ToolStorage
    @HouseState private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("이 앱에서는 용량만 확인합니다. 복사한 명령을 터미널에서 실행하면 휴지통을 거치지 않고 바로 삭제되며 되돌릴 수 없습니다.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let simulators = storage.simulators { list(simulators) }
                    if let models = storage.models { list(models) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ group: ToolStorage.Simulators) -> some View {
        section("iOS 시뮬레이터", count: group.rows.count, total: group.readable ? .total(group.rows.map(\.size)) : nil,
                note: group.readable ? "앱과 데이터의 크기입니다. 시뮬레이터 런타임은 포함하지 않습니다. 복제한 시뮬레이터는 파일을 함께 써서 실제로 늘어나는 공간이 더 적을 수 있습니다."
                    : "시뮬레이터 폴더를 읽지 못했습니다. 다른 위치로 연결된 폴더는 측정하지 않습니다.") {
            ForEach(group.rows) { row in
                line(id: row.id, name: row.name ?? "이름 확인 불가", detail: detail(row), size: row.size, command: row.command,
                     blocked: row.running == true ? "실행 중인 시뮬레이터입니다. 종료한 뒤 다시 검사하세요."
                        : row.running == nil ? "실행 여부를 확인하지 못해 명령을 복사할 수 없습니다." : "정보를 확인하지 못해 명령을 복사할 수 없습니다.",
                     folder: row.folder)
            }
        }
    }

    private func detail(_ row: ToolStorage.Simulator) -> String {
        let use = row.running == true ? "실행 중" : row.lastUsed.map { "마지막 실행 " + dayTime($0) } ?? "실행 기록 없음"
        return [row.runtime ?? "버전 확인 불가", row.name == nil && row.running != true ? nil : use].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private func list(_ group: ToolStorage.Models) -> some View {
        section("Ollama 모델", count: group.rows.count, total: group.rows.isEmpty ? nil : group.total,
                note: !group.readable ? "모델 폴더를 모두 읽지 못했습니다. 다른 위치로 연결된 폴더는 측정하지 않습니다."
                    : group.rows.contains(where: \.shared) ? "여러 모델이 함께 쓰는 파일은 합계에 한 번만 더합니다." : nil) {
            ForEach(group.rows) { row in
                line(id: row.id, name: row.name, detail: row.shared ? "다른 모델과 파일 공유" + (row.exclusive.map { "  ·  이 모델만 쓰는 용량 " + $0.text } ?? "") : nil,
                     size: row.size, command: row.command, blocked: "명령에 쓸 수 없는 이름입니다.", folder: group.folder)
            }
        }
    }

    private func section<Rows: View>(_ title: String, count: Int, total: ToolStorage.Size?, note: String?,
                                     @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(title: title, count: count > 0 ? count : nil)
                Spacer()
                Text(total?.text ?? "확인 불가").font(.headline.monospacedDigit())
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            LazyVStack(spacing: 0) { rows() }
        }
    }

    private func line(id: String, name: String, detail: String?, size: ToolStorage.Size, command: String?, blocked: String, folder: URL) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline).lineLimit(1).truncationMode(.middle).help(name)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(size.text).font(.callout.monospacedDigit().weight(.semibold))
                Button(copied == id ? "복사됨" : "삭제 명령 복사") {
                    guard let command else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copied = id
                }.controlSize(.small).disabled(command == nil).frame(width: 104, alignment: .trailing)
                    .help(command.map { $0 + "\n실행하면 휴지통을 거치지 않고 바로 삭제됩니다." } ?? blocked)
                Button { reveal(folder) } label: { Image(systemName: "folder") }.buttonStyle(.plain)
                    .help("Finder에서 폴더 보기").accessibilityLabel(name + " 폴더 보기")
            }.padding(.vertical, 9).padding(.trailing, 4)
        }
    }
}
