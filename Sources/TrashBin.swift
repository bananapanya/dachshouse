import Foundation

struct TrashItem: Identifiable {
    let url: URL
    let usage: Usage
    let added: Date?
    var stamp: Stamp?
    var id: String { url.path }
}
enum TrashState {
    case unknown, denied, failed(String), ready([TrashItem])
    var items: [TrashItem] { if case .ready(let list) = self { return list }; return [] }
    var bytes: Int64 { items.reduce(0) { $0 + $1.usage.bytes } }
    var summary: String? {
        guard case .ready(let list) = self else { return nil }
        return "\(list.count)개 · " + Usage.text(bytes, partial: list.contains { $0.usage.partial })
    }
}
enum TrashBin {
    static let home = userHome.appendingPathComponent(".Trash")
    /// Finder shows every volume's trash as one, and empties them together.
    static func roots() -> [URL] {
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return [home] + volumes.filter { $0.path.hasPrefix("/Volumes/") }.map { $0.appendingPathComponent(".Trashes/\(getuid())") }
            .filter { fm.fileExists(atPath: $0.path) }
    }
    /// Items in `known` keep the size they had, so listing a large Trash again only measures what is new.
    static func scan(_ roots: [URL] = roots(), known: [TrashItem] = []) -> TrashState {
        var urls = [URL]()
        for (i, root) in roots.enumerated() {
            do {
                urls += try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.addedToDirectoryDateKey])
                    .filter { $0.lastPathComponent != ".DS_Store" }
            } catch {
                guard i == 0 else { continue } // An unreadable external disk should not hide the main trash.
                return (error as NSError).code == NSFileReadNoPermissionError ? .denied : .failed(error.localizedDescription)
            }
        }
        let before = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let items = parallelMap(urls) { url in
            let stamp = Stamp(url.path)
            if let stamp, let item = before[url.path], item.stamp == stamp, !item.usage.partial { return item }
            return TrashItem(url: url, usage: Usage(url), added: (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate, stamp: stamp)
        }
        return .ready(items.sorted { $0.usage.bytes != $1.usage.bytes ? $0.usage.bytes > $1.usage.bytes : $0.id < $1.id })
    }
    /// Finder owns the trash, handles every volume, and needs only a one-time consent.
    static let script = "with timeout of 3600 seconds\ntell application \"Finder\" to empty trash\nend timeout"
    static func empty() throws {
        let result = try runCommand(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script])
        if let message = failure(code: result.code, output: String(decoding: result.data, as: UTF8.self)) { throw HouseError(message) }
    }
    static func failure(code: Int32, output: String) -> String? {
        guard code != 0 else { return nil }
        if output.contains("-1743") { return "시스템 설정 › 개인정보 보호 및 보안 › 자동화에서 DachsHouse의 Finder 제어를 켠 뒤 다시 시도하세요." }
        if output.contains("-128") { return "Finder에서 비우기를 취소했거나 휴지통이 이미 비어 있습니다." }
        if output.contains("-1712") { return "Finder가 아직 비우는 중입니다. 잠시 뒤 다시 확인하세요." }
        return "Finder가 휴지통을 비우지 못했습니다.\n" + output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
