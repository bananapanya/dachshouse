import AppKit
import IOKit.pwr_mgt

enum BackgroundTab: String, CaseIterable {
    case login = "로그인 항목", running = "실행 중", ports = "열린 포트", sleep = "잠자기"
}

struct LoginEntry: Identifiable {
    enum State: String { case enabled = "켬", disabled = "끔", blocked = "허용 안 됨", unknown = "설정 미확인" }
    let id: String
    let name: String
    let category: String
    let state: State
    let path: String?
    let executable: String?
    let owner: String?

    func isRunning(_ paths: Set<String>) -> Bool {
        [path, executable].compactMap { $0 }.contains(where: paths.contains)
    }

    // The dump may contain multiple accounts. Never merge other user or daemon records.
    static func parse(_ text: String, uid: uid_t) -> [Self]? {
        guard let section = text.components(separatedBy: "Records for UID ").dropFirst().first(where: {
            $0.split(whereSeparator: { $0 == " " || $0 == ":" }).first.map(String.init) == String(uid)
        }) else { return nil }
        var records = [[String: String]]()
        for block in section.components(separatedBy: "UUID:").dropFirst() {
            var record = [String: String]()
            for line in block.split(separator: "\n") {
                guard let index = line.firstIndex(of: ":") else { continue }
                let key = line[..<index].trimmingCharacters(in: .whitespaces)
                record[key] = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            }
            if record["Type"] != nil { records.append(record) }
        }
        guard !records.isEmpty else { return nil }
        let parents = Set(records.compactMap { $0["Parent Identifier"] })
        var entries = [String: Self]()
        for row in records {
            guard let type = kind(row), let key = row["Identifier"], !key.isEmpty else { continue }
            let category: String
            if type.hasSuffix("login item") { category = "로그인 항목" }
            else if type.hasSuffix("agent") { category = "백그라운드 에이전트" }
            else if type.hasSuffix("app"), !parents.contains(key) { category = "등록 앱" }
            else { continue }
            let flags = Set((row["Disposition"] ?? "").lowercased().split { !$0.isLetter }.map(String.init))
            let state: State = flags.contains("disallowed") ? .blocked : flags.contains("disabled") ? .disabled :
                flags.isSuperset(of: ["enabled", "allowed"]) ? .enabled : .unknown
            let file = row["URL"].flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0.standardizedFileURL.path : nil }
            let program = row["Executable Path"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            let owner = row["Parent Identifier"].flatMap { id in
                records.first { $0["Identifier"] == id && kind($0)?.hasSuffix("app") == true }?["Name"]
            }
            let id = type + "|" + key + "|" + (file ?? "")
            entries[id] = Self(id: id, name: row["Name"] ?? key, category: category, state: state,
                               path: file, executable: program, owner: owner)
        }
        // An unrecognised dump must not replace the baseline with an empty set.
        return entries.isEmpty ? nil : Array(entries.values)
    }

    /// macOS puts words such as "legacy", "managed" or "curated" in front, and combines them.
    private static func kind(_ record: [String: String]) -> String? {
        record["Type"]?.components(separatedBy: " (").first?.lowercased()
    }

    static func registered() -> [Self]? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sfltool")
        process.arguments = ["dumpbtm"]
        process.environment = utf8Environment
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // The administrator password is typed while this runs.
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return parse(String(decoding: data, as: UTF8.self), uid: getuid())
    }

    static func local(_ layout: Layout) -> [Self] {
        layout.launchAgents().map { item in
            let url = URL(fileURLWithPath: item.program)
            let owner = item.program.range(of: ".app/Contents/").map { range in
                URL(fileURLWithPath: String(item.program[..<range.lowerBound])).lastPathComponent
            }
            return Self(id: item.url.path, name: item.label, category: "사용자 에이전트", state: .unknown,
                        path: item.url.path, executable: url.path, owner: owner)
        }
    }
}

struct LoginSnapshot {
    private(set) var rows = [LoginEntry]()
    private(set) var additions = Set<String>()
    /// When the registered items were read. nil while only this account's own agents are known.
    private(set) var date: Date?
    var partial: Bool { registered == nil }
    private var registered: [LoginEntry]?
    private var baseline: Set<String>?

    /// Without `read`, only the agents were read again. The registered items keep their time and marks.
    mutating func update(local: [LoginEntry], read: [LoginEntry]? = nil, at date: Date = Date()) {
        if let read { registered = read; self.date = date }
        let entries = registered ?? []
        let paths = Set(entries.compactMap(\.path))
        let merged = entries + local.filter { !paths.contains($0.path ?? "") }
        rows = merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard read != nil else { return }
        let ids = Set(merged.map(\.id))
        additions = baseline.map(ids.subtracting) ?? []
        baseline = ids
    }
}

struct SleepRequest: Identifiable {
    let pid: Int32
    let process: String
    let type: String
    var id: String { "\(pid)-\(type)" }
    var title: String { type == "PreventUserIdleDisplaySleep" ? "화면 꺼짐 방지" : "잠자기 방지" }

    /// Many apps still ask with the older NoIdleSleep and NoDisplaySleep names.
    private static let names = [
        "PreventUserIdleSystemSleep": "PreventUserIdleSystemSleep", "NoIdleSleepAssertion": "PreventUserIdleSystemSleep",
        "PreventUserIdleDisplaySleep": "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion": "PreventUserIdleDisplaySleep",
        "PreventSystemSleep": "PreventSystemSleep",
    ]

    static func parsed(_ records: [NSNumber: [[String: Any]]]) -> [Self] {
        var result = [String: Self]()
        for (pid, requests) in records {
            for item in requests {
                guard let given = (item["AssertionTrueType"] ?? item["AssertType"]) as? String,
                      let type = names[given],
                      (item["AssertLevel"] as? Int ?? 0) > 0 else { continue }
                let row = Self(pid: pid.int32Value, process: item["Process Name"] as? String ?? "프로세스", type: type)
                result[row.id] = row
            }
        }
        return result.values.sorted { $0.pid < $1.pid }
    }

    static func read() -> [Self]? {
        var value: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&value) == 0,
              let records = value?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return nil }
        return parsed(records)
    }
}
