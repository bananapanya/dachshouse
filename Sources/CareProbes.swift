import Foundation

// Keep diagnostics' machine-readable output separate from tool warnings.
enum CareProbe {
    static func run(_ path: String, _ args: [String], timeout: Double = 10, env: [String: String]? = nil) -> Data? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.environment = env
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = pipe
        do { try task.run() } catch { return nil }
        let deadline = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }

    static func plist(_ data: Data?) -> Any? {
        guard let data else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil)
    }
}

struct BackupStatus {
    struct Destination: Equatable {
        let name: String
        let mounted: Bool
    }
    let date: Date
    let destinations: [Destination]?
    let last: Date?
    var recorded: Date?

    var summary: String {
        if let last { return "최근 완료  " + dayTime(last) }
        if destinations?.isEmpty == true { return "백업 대상 미설정" }
        if let recorded { return "최근 백업 기록  " + dayTime(recorded) + " · 완료 미확인" }
        return destinations == nil ? "백업 설정 확인 불가" : "최근 완료 시각 확인 불가"
    }

    static func parse(_ value: Any?) -> [Destination]? {
        if let dict = value as? [String: Any] {
            if dict.isEmpty { return [] }
            if let list = dict["Destinations"] { return parse(list) }
            if let name = dict["Name"] as? String ?? dict["DestinationName"] as? String, !name.isEmpty {
                let mount = dict["Mount Point"] as? String ?? dict["MountPoint"] as? String
                return [.init(name: name, mounted: mount?.hasPrefix("/") == true)]
            }
            if let nested = dict as? [String: [String: Any]] { return parse(Array(nested.values)) }
        }
        guard let rows = value as? [[String: Any]] else { return nil }
        var result = [Destination]()
        for row in rows {
            guard let item = parse(row), !item.isEmpty else { return nil }
            result += item
        }
        return result.sorted { $0.name < $1.name }
    }

    static func timestamp(_ text: String, now: Date) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        return text.split(whereSeparator: \.isNewline).compactMap { line -> Date? in
            guard let date = format.date(from: String(line)), format.string(from: date) == line, date <= now else { return nil }
            return date
        }.max()
    }

    // A stored snapshot date is a hint only. It cannot confirm a completed or restorable backup.
    static func recordedDate(_ value: Any?, now: Date) -> Date? {
        guard let root = value as? [String: Any], let targets = root["Destinations"] as? [[String: Any]] else { return nil }
        return targets.flatMap { $0["SnapshotDates"] as? [Date] ?? [] }.filter { $0 <= now }.max()
    }

    static func read() -> Self {
        let tool = "/usr/bin/tmutil"
        let destinations = parse(CareProbe.plist(CareProbe.run(tool, ["destinationinfo", "-X"])))
        let latest = destinations?.isEmpty == true ? nil : CareProbe.run(tool, ["latestbackup", "-t"])
        let now = Date()
        let last = latest.flatMap { timestamp(String(decoding: $0, as: UTF8.self), now: now) }
        var result = Self(date: now, destinations: destinations, last: last)
        if last == nil, destinations?.isEmpty == false {
            let url = URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")
            result.recorded = recordedDate(CareProbe.plist(try? Data(contentsOf: url)), now: now)
        }
        return result
    }
}

struct DriveStatus: Identifiable {
    let url: URL
    let uuid: String?
    let name: String
    let category: String
    let format: String?
    let writable: Bool?
    let smart: String?
    let capacity: VolumePoint?
    var id: String { uuid ?? url.path }
    var failing: Bool { smart == "Failing" }
    /// diskutil answers in English on every Mac.
    var smartText: String {
        switch smart {
        case "Verified": return "정상"
        case "Failing": return "이상 · 데이터를 백업하세요"
        case "Not Supported": return "지원 안 함"
        default: return smart ?? "확인 불가"
        }
    }

    static func read(_ url: URL) -> Self {
        let data = CareProbe.run("/usr/sbin/diskutil", ["info", "-plist", url.path], timeout: 4)
        let info = CareProbe.plist(data) as? [String: Any] ?? [:]
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeIsInternalKey, .volumeLocalizedNameKey,
                                         .volumeIsReadOnlyKey, .volumeLocalizedFormatDescriptionKey]
        let values = try? url.resourceValues(forKeys: keys)
        let builtIn = info["Internal"] as? Bool ?? values?.volumeIsInternal
        let image = info["BusProtocol"] as? String == "Disk Image"
        return .init(url: url, uuid: values?.volumeUUIDString ?? info["VolumeUUID"] as? String,
                     name: values?.volumeLocalizedName ?? (url.path == "/" ? "시스템 볼륨" : url.lastPathComponent),
                     category: image ? "디스크 이미지" : builtIn.map { $0 ? "내장" : "외장" } ?? "위치 미확인",
                     format: info["FilesystemUserVisibleName"] as? String ?? values?.volumeLocalizedFormatDescription,
                     writable: values?.volumeIsReadOnly.map { !$0 },
                     smart: info["SMARTStatus"] as? String, capacity: VolumePoint.read(at: url))
    }

    static func list() -> [Self] {
        let mounts = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: .skipHiddenVolumes) ?? []
        let urls = [URL(fileURLWithPath: "/")] + mounts.filter {
            $0.path.hasPrefix("/Volumes/") && (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        }
        var seen = Set<String>()
        return parallelMap(urls, read).filter { seen.insert($0.id).inserted }
    }
}

struct DriveLog {
    struct Change: Identifiable {
        let id = UUID()
        let date: Date
        let name: String
        let mounted: Bool
    }
    private(set) var changes = [Change]()
    private var previous = [String: VolumePoint]()
    private(set) var deltas = [String: Int64]()
    var revision: UUID? { changes.first?.id }

    mutating func note(_ url: URL, mounted: Bool, at date: Date = Date()) {
        guard url.path.hasPrefix("/Volumes/") else { return }
        changes.insert(.init(date: date, name: url.lastPathComponent, mounted: mounted), at: 0)
        changes = Array(changes.prefix(60))
    }

    mutating func update(_ drives: [DriveStatus], ifUnchangedSince snapshot: UUID?) -> Bool {
        guard snapshot == revision else { return false }
        deltas.removeAll()
        for drive in drives {
            guard let key = drive.uuid, !key.isEmpty, let p = drive.capacity, p.valid else { continue }
            if let a = previous[key], a.total == p.total, p.date > a.date { deltas[key] = p.free - a.free }
            previous[key] = p
        }
        if previous.count > 120 { previous = previous.filter { key, _ in drives.contains { $0.uuid == key } } }
        return true
    }
}

struct LinkQuality {
    let date: Date
    let latency, down, up, responsiveness: Double?
    static func parse(_ data: Data) -> Self? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["error"] == nil else { return nil }
        func number(_ key: String) -> Double? {
            guard let n = json[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
            return n.doubleValue
        }
        let sample = Self(date: Date(), latency: number("base_rtt") ?? number("idle_latency"),
                          down: number("dl_throughput"), up: number("ul_throughput"), responsiveness: number("responsiveness"))
        return [sample.latency, sample.down, sample.up, sample.responsiveness].contains { $0 != nil } ? sample : nil
    }
}

struct ToolFootprint: Identifiable {
    let name: String
    let folders: [(URL, Usage?)]
    var processes: Int?
    var memory: Int64?
    var id: String { name }

    static func list(_ layout: Layout, apps: [MemoryApp], rows: [MemoryProcess]?,
                     path: (pid_t) -> String? = MemoryProcess.path(of:)) -> [Self] {
        let node = layout.devRules().filter { $0.owner == "Node" }.map(\.url)
        let paths: [(String, [URL])] = [
            ("Docker", [layout.home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms")]),
            ("Xcode", [layout.home.appendingPathComponent("Library/Developer/Xcode/DerivedData")]),
            ("Node", [layout.home.appendingPathComponent(".npm/_cacache"), layout.home.appendingPathComponent(".npm/_npx")] + node),
            ("Claude", [layout.claude.appendingPathComponent("projects")]),
            ("Codex", [layout.codex.appendingPathComponent("sessions")])
        ]
        var byTool = [String: [MemoryProcess]]()
        var grouped = Set<MemoryProcess.ID>()
        let bundles = ["com.docker.docker": "Docker", "com.apple.dt.xcode": "Xcode",
                       "com.openai.codex": "Codex", "com.anthropic.claudefordesktop": "Claude"]
        for group in MemoryGroup.group(rows ?? [], apps: apps) {
            if let name = bundles[group.app.bundle.lowercased()] {
                byTool[name, default: []] += group.members
                grouped.formUnion(group.members.map(\.id))
            }
        }
        let known = ["node":"Node", "docker":"Docker", "xcodebuild":"Xcode", "claude":"Claude", "codex":"Codex"]
        for row in rows ?? [] where !grouped.contains(row.id) {
            if let name = known[row.name.lowercased()] { byTool[name, default: []].append(row) }
            // Claude Code's own installer names the program after its version.
            else if row.name.first?.isNumber == true, path(row.id.pid)?.contains("/claude/versions/") == true { byTool["Claude", default: []].append(row) }
        }
        return parallelMap(paths) { name, urls in
            let targets: [(URL, Usage?)] = urls.map { url in
                guard physical(url), Stamp(url.path)?.directory == true else { return (url, nil) }
                return (url, Usage(url))
            }.sorted { ($0.1?.bytes ?? -1) > ($1.1?.bytes ?? -1) }
            let matching = byTool[name] ?? []
            return Self(name: name, folders: targets, processes: rows == nil ? nil : matching.count,
                        memory: matching.isEmpty ? nil : matching.reduce(0) { $0 + $1.bytes })
        }
    }
}
