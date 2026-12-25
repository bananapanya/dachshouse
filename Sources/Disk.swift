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
/// Space macOS says it can free on demand. Finder already counts it as available; `VolumePoint.free` does not.
enum ReclaimableSpace {
    static let minimum: Int64 = 1_000_000_000
    /// Asks another process for its estimate, so keep it off the main thread.
    static func read(at url: URL = userHome) -> Int64? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let available = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        // Compare readings taken together; the point on screen may be minutes old.
        return extra(available: available ?? nil, volume: VolumePoint.read(at: url))
    }
    /// Volumes without an estimate report 0, which must not read as "nothing to free".
    static func extra(available: Int64?, volume: VolumePoint?) -> Int64? {
        guard let available, let volume, volume.valid, available > 0, available <= volume.total else { return nil }
        let extra = available - volume.free
        return extra >= minimum ? extra : nil
    }
    static func note(_ bytes: Int64) -> String {
        "필요하면 macOS가 약 \(diskText(bytes))를 더 확보할 수 있습니다. Finder는 이 용량까지 여유 공간으로 표시합니다."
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
        var measured = [(URL, Bool)]()
        for u in files {
            guard let stamp = Stamp(u.path) else { incomplete = true; continue }
            guard stamp.regular || stamp.directory else { continue }
            measured.append((u, stamp.directory))
        }
        // One large child, such as Xcode in Applications, should not hold up every child behind it.
        rows = parallelMap(measured) { FolderEntry(path: $0.0.path, directory: $0.1, usage: Usage($0.0)) }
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
        let transcripts = selected.filter { $0.kind == .history && $0.stamp.regular }.map(\.id)
        let openPaths = Self.openFiles(transcripts)
        // A helper or a command line tool can be writing in a folder while no app that owns it is running.
        // Not for an app itself: whatever shows its icon, the Notification Center included, keeps a file of the bundle open.
        let folders = selected.filter { $0.stamp.directory && $0.kind != .app }.map(\.id)
        let held = folders.isEmpty ? [:] : Self.openInside(folders)
        for (origin, items) in groups {
            let allowed: [Rule]
            switch origin {
            case .app(let path):
                allowed = apps.first(where: { $0.id == path }).map { appRules($0, apps: apps) } ?? []
            case .ai: allowed = aiRules()
            // Only the selected paths are looked up, so the rules for everything else need not be worked out again.
            case .dev: allowed = devRules(only: Set(items.map(\.url.path)))
            case .leftover: allowed = leftovers(apps: apps, only: Set(items.map(\.url.path)))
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
                guard let rule = rules[path], item.kind == rule.kind, rule.currentStamp() == item.stamp else {
                    fail("검사 후 바뀌었거나 옮길 대상에서 빠졌습니다. 다시 검사하세요"); continue
                }
                if let reason = rule.inUse(item.stamp) { fail(reason); continue }
                var current = item
                // A tool cache is never locked by recent use, so walking it again would decide nothing.
                if item.origin == .dev && item.kind != .cache { current.size = Usage(item.url) }
                if let reason = current.recentUse { fail(reason); continue }
                if openPaths.contains(path) {
                    fail("현재 사용 중인 기록"); continue
                }
                if item.stamp.directory, item.kind != .app, let reason = Self.heldReason(path, in: held) { fail(reason); continue }
                // tccutil needs the app in place, so this has to come before the move.
                if item.kind == .app, let permissions, let app = apps.first(where: { $0.id == path }) {
                    report.notes.append(clearPermissions(of: app, apps: apps, using: permissions))
                }
                let agent = agentLabel(item.url)
                do { try move(item.url); report.moved.append(path); endMovedAgent(agent, item.url, in: &report) }
                catch { fail(error.localizedDescription) }
            }
        }
        return report
    }
    static func openFiles(_ files: [String]) -> Set<String> {
        struct Node: Hashable { let device: Int32; let inode: UInt64 }
        var result = Set<String>()
        // Every run walks all processes, so few large batches are faster. 500 full-length paths still fit in ARG_MAX.
        for start in stride(from: 0, to: files.count, by: 500) {
            let batch = Array(files[start..<min(start + 500, files.count)])
            var nodes = [Node: [String]]()
            for path in batch {
                if let s = Stamp(path) { nodes[Node(device: s.device, inode: s.inode), default: []].append(path) } else { result.insert(path) }
            }
            let p = Process(), pipe = Pipe(), errors = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            p.arguments = ["-nP", "-w", "-a", "-u", NSUserName(), "-FDi0", "--"] + batch
            p.environment = utf8Environment
            p.standardOutput = pipe
            p.standardError = errors
            do {
                try p.run()
                var complaints = Data()
                let drained = DispatchGroup()
                DispatchQueue.global(qos: .userInitiated).async(group: drained) { complaints = errors.fileHandleForReading.readDataToEndOfFile() }
                let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
                drained.wait()
                p.waitUntilExit()
                // lsof exits with 1 both when nothing is open and when it failed; only stderr tells them apart.
                guard p.terminationStatus == 0 || p.terminationStatus == 1,
                      let gone = missingPaths(String(decoding: complaints, as: UTF8.self)) else {
                    result.formUnion(batch)
                    continue
                }
                result.formUnion(gone)
                // Matched by file, not by name: lsof escapes characters its locale cannot print.
                var device: Int32?
                for field in bytes.split(separator: 0) {
                    let field = String(decoding: field.drop(while: { $0 == 10 }), as: UTF8.self)
                    if field.hasPrefix("D0x") { device = UInt32(field.dropFirst(3), radix: 16).map(Int32.init(bitPattern:)) }
                    else if field.first == "i", let device, let inode = UInt64(field.dropFirst()) {
                        result.formUnion(nodes[Node(device: device, inode: inode)] ?? [])
                    }
                }
            } catch { result.formUnion(batch) }
        }
        return result
    }
    static func heldReason(_ folder: String, in held: [String: String]?) -> String? {
        guard let held else { return "사용 중인지 확인하지 못했습니다" }
        return held[folder].map { "사용 중인 프로세스 · " + $0 }
    }
    /// The folders among `folders` in which a process of this user has a file open or is working, with the name of one such process.
    /// Nil when lsof could not say. A folder cannot be asked about by file, so every open file is listed once and matched by path.
    static func openInside(_ folders: [String]) -> [String: String]? {
        // The kernel reports /private/var where the app says /var, and the spelling stored on disk.
        func canonical(_ path: String) -> String {
            guard let real = realpath(path, nil) else { return path.lowercased() }
            defer { free(real) }
            return String(cString: real).lowercased()
        }
        let wanted = Dictionary(folders.map { (canonical($0), $0) }, uniquingKeysWith: { first, _ in first })
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-w", "-a", "-u", NSUserName(), "-Fpcn0"]
        p.environment = utf8Environment
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, !bytes.isEmpty else { return nil }
        var result = [String: String](), command = "", own = false
        let me = String(getpid())
        for field in bytes.split(separator: 0) {
            let field = field.drop(while: { $0 == 10 })
            guard let tag = field.first else { continue }
            // This app reads what it lists. A file it still has open says nothing about anyone else.
            if tag == UInt8(ascii: "p") { own = String(decoding: field.dropFirst(), as: UTF8.self) == me; continue }
            if tag == UInt8(ascii: "c") { command = String(decoding: field.dropFirst(), as: UTF8.self); continue }
            guard !own, tag == UInt8(ascii: "n"), field.dropFirst().first == UInt8(ascii: "/") else { continue }
            var rest = Substring(String(decoding: field.dropFirst(), as: UTF8.self).lowercased())
            while true {
                if let folder = wanted[String(rest)], result[folder] == nil { result[folder] = command }
                guard let slash = rest.lastIndex(of: "/"), slash > rest.startIndex else { break }
                rest = rest[..<slash]
            }
        }
        return result
    }
    /// Paths lsof could not find, or nil when it reported anything else.
    static func missingPaths(_ stderr: String) -> [String]? {
        var paths = [String]()
        for line in stderr.split(separator: "\n") where !line.isEmpty {
            let prefix = "lsof: status error on ", suffix = ": No such file or directory"
            guard line.hasPrefix(prefix), line.hasSuffix(suffix) else { return nil }
            paths.append(String(line.dropFirst(prefix.count).dropLast(suffix.count)))
        }
        return paths
    }
}
