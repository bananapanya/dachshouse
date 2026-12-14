import AppKit
import Foundation

struct VolumePoint: Codable {
    var date: Date
    var total: Int64
    var free: Int64
    static func read(at url: URL = userHome) -> Self? {
        guard let info = try? fm.attributesOfFileSystem(forPath: url.path),
              let capacity = (info[.systemSize] as? NSNumber)?.int64Value,
              let available = (info[.systemFreeSize] as? NSNumber)?.int64Value, capacity > 0 else { return nil }
        return .init(date: Date(), total: capacity, free: available)
    }
}
struct FolderEntry: Codable, Identifiable {
    var path: String
    var directory: Bool
    var usage: Usage
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}
struct FolderSnapshot: Codable {
    var date: Date
    var rows: [FolderEntry]
    var incomplete: Bool?
    var bytes: Int64 { rows.reduce(0) { $0 + $1.usage.bytes } }
    var partial: Bool { incomplete == true || rows.contains { $0.usage.partial } }
    static func scan(_ root: URL) throws -> Self {
        guard physical(root), Stamp(root.path)?.directory == true else { throw CocoaError(.fileReadNoSuchFile) }
        let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var rows = [FolderEntry]()
        var incomplete = false
        for u in files {
            guard let stamp = Stamp(u.path) else { incomplete = true; continue }
            guard stamp.regular || stamp.directory else { continue }
            rows.append(FolderEntry(path: u.path, directory: stamp.directory, usage: Usage(u)))
        }
        return .init(date: Date(), rows: rows.sorted { $0.usage.bytes > $1.usage.bytes }, incomplete: incomplete)
    }
}
struct FolderTotal: Codable {
    let date: Date
    let bytes: Int64
}
struct Watched: Codable, Identifiable {
    var path: String
    var last: FolderSnapshot?
    var before: FolderSnapshot?
    var daily: [FolderTotal]?
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    mutating func record(_ snapshot: FolderSnapshot) {
        // Keep daily totals only. Backfill the last two full measurements on upgrade.
        let calendar = Calendar.current
        var totals = daily ?? []
        for value in [before, last, snapshot].compactMap({ $0 }) where !value.partial {
            totals.removeAll { calendar.isDate($0.date, inSameDayAs: value.date) }
            totals.append(FolderTotal(date: value.date, bytes: value.bytes))
        }
        daily = totals.filter { (0...32 * 86400).contains(snapshot.date.timeIntervalSince($0.date)) }
        before = last
        last = snapshot
    }
}
struct DiskHistory: Codable {
    var points: [VolumePoint] = []
    var folders: [Watched] = []
    static var storage: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DachsHouse/monitor-v1.json")
    }
    static func read() throws -> Self {
        guard fm.fileExists(atPath: storage.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: storage))
    }
    func save() throws {
        try fm.createDirectory(at: Self.storage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.storage, options: .atomic)
    }
    mutating func sample(_ p: VolumePoint) {
        points.append(p)
        // Keep one older sample per hour and minute samples for the most recent day.
        let recent = p.date.addingTimeInterval(-86400)
        let oldest = p.date.addingTimeInterval(-32 * 86400)
        var previousHour = Int.min
        points = points.filter {
            if $0.date < oldest { return false }
            if $0.date >= recent { return true }
            let hour = Int($0.date.timeIntervalSince1970 / 3600)
            defer { previousHour = hour }
            return hour != previousHour
        }
    }
}

struct TrashReport {
    var moved: [String] = []
    var failed: [String] = []
    var notes: [String] = []
}
extension Layout {
    /// Permissions are reset only when `permissions` is given, and only for an app that passed every check.
    func moveToTrash(_ selected: [Candidate], permissions: PermissionReset? = nil, move: (URL) throws -> Void = { url in
        try fm.trashItem(at: url, resultingItemURL: nil)
    }) -> TrashReport {
        var report = TrashReport()
        let apps = selected.contains(where: { $0.origin != .ai && $0.origin != .dev }) ? inventory() : []
        let groups = Dictionary(grouping: selected, by: \.origin)
        let running = { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
        let transcripts = selected.filter { $0.kind == .history && $0.stamp.regular }.map(\.id)
        let openPaths = Self.openFiles(transcripts)
        for (origin, items) in groups {
            let allowed: [Rule]
            switch origin {
            case .app(let path):
                allowed = apps.first(where: { $0.id == path }).map { appRules($0, apps: apps) } ?? []
            case .ai: allowed = aiRules()
            case .dev: allowed = devRules()
            case .leftover: allowed = leftovers(apps: apps)
            }
            let rules = Dictionary(allowed.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
            var failedBundle = false
            for item in items.sorted(by: { $0.kind == .app && $1.kind != .app }) {
                let path = item.url.path
                func fail(_ reason: String) {
                    report.failed.append(shortPath(item.url) + "  ·  " + reason)
                    if item.kind == .app { failedBundle = true }
                }
                guard !failedBundle else { fail("앱 본체 이동 실패"); continue }
                guard let rule = rules[path], item.kind == rule.kind, physical(item.url),
                      let stamp = Stamp(path), stamp == item.stamp else {
                    fail("검사 후 변경되었거나 이동 대상에서 제외됨. 다시 검사하세요"); continue
                }
                if let id = rule.ownerID, running().contains(id) { fail("앱을 종료한 뒤 다시 시도하세요"); continue }
                if runsInside(path) { fail("이 위치에서 실행 중인 앱을 종료하세요"); continue }
                var current = item
                if item.origin == .dev { current.size = Usage(item.url) }
                if let reason = current.recentUse { fail(reason); continue }
                if openPaths.contains(path) {
                    fail("현재 사용 중인 기록"); continue
                }
                // tccutil needs the app in place, so this has to come before the move.
                if item.kind == .app, let permissions, let app = apps.first(where: { $0.id == path }) {
                    report.notes.append(clearPermissions(of: app, apps: apps, using: permissions))
                }
                do { try move(item.url); report.moved.append(path) }
                catch { fail(error.localizedDescription) }
            }
        }
        return report
    }
    static func openFiles(_ files: [String]) -> Set<String> {
        var result = Set<String>()
        for start in stride(from: 0, to: files.count, by: 64) {
            let batch = Array(files[start..<min(start + 64, files.count)])
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            p.arguments = ["-nP", "-a", "-u", NSUserName(), "-Fn0", "--"] + batch
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                guard p.terminationStatus == 0 || p.terminationStatus == 1 else {
                    result.formUnion(batch)
                    continue
                }
                for field in bytes.split(separator: 0) {
                    let field = field.drop(while: { $0 == 10 })
                    if field.first == 110 { result.insert(String(decoding: field.dropFirst(), as: UTF8.self)) }
                }
            } catch { result.formUnion(batch) }
        }
        return result
    }
}
