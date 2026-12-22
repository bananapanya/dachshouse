import AppKit
import Foundation

/// A crash or resource report macOS wrote on its own. Read only; names stay in memory and never reach the saved history.
struct MacReport: Identifiable {
    enum Kind: String, CaseIterable {
        case panic, crash, hang, disk, cpu, wakeups, shutdown
        var label: String {
            switch self {
            case .panic: return "Mac이 오류로 재시동됨"
            case .crash: return "예기치 않게 종료됨"
            case .hang: return "응답 없음"
            case .disk: return "디스크 쓰기 과다"
            case .cpu: return "CPU 사용 과다"
            case .wakeups: return "대기 상태를 자주 깨움"
            case .shutdown: return "시스템 종료 지연"
            }
        }
    }
    enum Section { case app, other, mac }
    /// Who a report is about. A tool inside Xcode or a framework is not the app that happens to contain it.
    struct Owner {
        let name: String
        let section: Section
        let appPath: String?
        /// An extension or helper stopped. The app itself may have kept running.
        let component: String?

        init(path: String, process: String) {
            let parts = path.components(separatedBy: "/")
            if let i = parts.firstIndex(where: { $0.hasSuffix(".app") }), !parts[..<i].contains(where: { $0.hasSuffix(".framework") }),
               !(parts.count > i + 2 && parts[i + 2] == "Developer") {
                name = String(parts[i].dropLast(4))
                section = .app
                appPath = parts[...i].joined(separator: "/")
                component = parts.count == i + 4 && parts[i + 2] == "MacOS" ? nil : process
            } else {
                name = process
                section = .other
                appPath = nil
                component = nil
            }
        }
    }

    let file: URL
    let kind: Kind
    let date: Date
    let section: Section
    let name: String
    var component: String?
    var app: URL?
    var bundle = ""
    var launcher: String?
    var detail = ""
    var id: String { file.path }
    var key: String { "\(section)-" + (app?.path ?? name) }
    var label: String { component != nil && kind == .crash ? "구성 요소가 예기치 않게 종료됨" : kind.label }

    /// `resolve` finds an installed app by bundle ID.
    static func parse(_ file: URL, _ data: Data, resolve: (String) -> URL?) -> Parsed {
        switch file.pathExtension {
        case "ips", "panic": return incident(file, data, resolve)
        case "shutdownStall":
            // The body is a binary sample. Only the file name carries the time.
            let name = file.lastPathComponent
            guard let found = name.range(of: #"\d{4}-\d\d-\d\d-\d{6}"#, options: .regularExpression),
                  let date = date(String(name[found]), format: "yyyy-MM-dd-HHmmss") else { return .unreadable }
            return .report(Self(file: file, kind: .shutdown, date: date, section: .mac, name: "Mac"))
        default: return resource(file, data, resolve)
        }
    }
    enum Parsed {
        case report(MacReport)
        case ignored
        case unreadable
        var report: MacReport? { if case let .report(value) = self { return value }; return nil }
    }

    private static func incident(_ file: URL, _ data: Data, _ resolve: (String) -> URL?) -> Parsed {
        let split = data.firstIndex(of: 10) ?? data.endIndex
        guard let head = (try? JSONSerialization.jsonObject(with: data[..<split])) as? [String: Any],
              let type = head["bug_type"] as? String else { return .unreadable }
        guard type == "309" || type == "210" else { return .ignored }
        guard let date = date(head["timestamp"] as? String ?? "") else { return .unreadable }
        if type == "210" { return .report(Self(file: file, kind: .panic, date: date, section: .mac, name: "Mac")) }
        // macOS files a "simulated" crash for a fault the process survived.
        if (head["is_simulated"] as? NSNumber)?.boolValue == true { return .ignored }
        guard split < data.endIndex, let body = (try? JSONSerialization.jsonObject(with: data[split...])) as? [String: Any],
              let process = body["procName"] as? String ?? head["app_name"] as? String else { return .unreadable }
        if (body["isSimulated"] as? NSNumber)?.boolValue == true { return .ignored }
        var report = make(file, .crash, date, path: body["procPath"] as? String ?? "", process: process,
                          bundle: head["bundleID"] as? String, coalition: body["coalitionName"] as? String, resolve)
        if let version = head["app_version"] as? String, !version.isEmpty { report.detail = "버전 " + version }
        return .report(report)
    }

    private static func resource(_ file: URL, _ data: Data, _ resolve: (String) -> URL?) -> Parsed {
        var fields = [String: String]()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n", maxSplits: 80) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            if fields[key] == nil { fields[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
        }
        guard let event = fields["Event"] else { return .unreadable }
        let kinds: [String: Kind] = ["disk writes": .disk, "cpu usage": .cpu, "wakeups": .wakeups, "hang": .hang]
        guard let kind = kinds[event] else { return .ignored }
        guard let process = fields["Command"], let date = date(fields["End time"] ?? fields["Date/Time"] ?? "") else { return .unreadable }
        let coalition = fields["Resource Coalition"]?.components(separatedBy: "\"").dropFirst().first
        var report = make(file, kind, date, path: fields["Path"] ?? "", process: process, bundle: fields["Identifier"], coalition: coalition, resolve)
        switch kind {
        case .disk:
            let writes = fields["Writes"] ?? ""
            let units: [String: Double] = ["KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12]
            if let n = numbers(#"^([\d.]+) [KMGT]B .*? over (\d+) seconds"#, writes), let unit = units[writes.components(separatedBy: " ")[1]] {
                report.detail = span(n[1]) + " 동안 " + diskText(Int64(n[0] * unit)) + " 기록"
            }
        case .cpu:
            if let n = numbers(#"over (\d+) seconds \(([\d.]+)% cpu average"#, fields["CPU"]) {
                report.detail = span(n[0]) + " 동안 코어 한 개 기준 평균 \(Int(n[1].rounded()))%"
            }
        case .wakeups:
            if let n = numbers(#"over the last (\d+) seconds \(([\d.]+) wakeups per second"#, fields["Wakeups"]) {
                report.detail = span(n[0]) + " 동안 초당 평균 \(Int(n[1].rounded()))회"
            }
        case .hang:
            if let n = numbers(#"^([\d.]+)s"#, fields["Duration"]), n[0] >= 1 { report.detail = span(n[0]) + " 동안 멈춤" }
        default: break
        }
        if fields["Action taken"]?.localizedCaseInsensitiveContains("kill") == true {
            report.detail += (report.detail.isEmpty ? "" : " · ") + "macOS가 종료함"
        }
        return .report(report)
    }

    private static func make(_ file: URL, _ kind: Kind, _ date: Date, path: String, process: String, bundle: String?,
                             coalition: String?, _ resolve: (String) -> URL?) -> Self {
        let owner = Owner(path: path, process: process)
        var report = Self(file: file, kind: kind, date: date, section: owner.section, name: owner.name, component: owner.component)
        if let appPath = owner.appPath {
            // Reports hide user folders ("/Users/USER/*"), so fall back to the bundle ID and require the same app name.
            let direct = URL(fileURLWithPath: appPath)
            let match = [bundle, coalition].compactMap { $0 }.lazy.compactMap(resolve).first { $0.lastPathComponent == direct.lastPathComponent }
            report.app = fm.fileExists(atPath: appPath) ? direct : match
            let found = report.app.flatMap(Bundle.init(url:))
            report.bundle = found?.bundleIdentifier ?? ""
            // Some apps keep helpers next to their main program.
            if let main = found?.executableURL?.lastPathComponent, main != (path as NSString).lastPathComponent { report.component = process }
        }
        // Work an app started is counted under that app by macOS, such as a compiler run from an editor.
        if let coalition, coalition != report.bundle, coalition != bundle, let app = resolve(coalition), app != report.app {
            report.launcher = title(app)
        }
        return report
    }

    static func title(_ app: URL) -> String {
        let name = fm.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
    private static func numbers(_ pattern: String, _ text: String?) -> [Double]? {
        guard let text, let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let values = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).flatMap { Double(text[$0]) } }
        return values.count == match.numberOfRanges - 1 ? values : nil
    }
    private static func span(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s >= 3600 { return "\(s / 3600)시간" + (s % 3600 >= 60 ? " \(s % 3600 / 60)분" : "") }
        return s >= 60 ? "\(s / 60)분" + (s % 60 > 0 ? " \(s % 60)초" : "") : "\(s)초"
    }
    /// "2026-12-15 16:16:56.00 +0900". The number of fraction digits differs between report types.
    private static func date(_ text: String, format: String? = nil) -> Date? {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = format ?? "yyyy-MM-dd HH:mm:ss Z"
        return reader.date(from: format == nil ? text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression) : text)
    }
}

/// Reports about one app or process, newest first.
struct ReportGroup: Identifiable {
    let reports: [MacReport]
    var latest: MacReport { reports[0] }
    var id: String { latest.key }
    var name: String { latest.app.map(MacReport.title) ?? latest.name }
    var summary: String {
        var counts = [(String, Int)]()
        for report in reports {
            if let i = counts.firstIndex(where: { $0.0 == report.label }) { counts[i].1 += 1 } else { counts.append((report.label, 1)) }
        }
        return counts.map { $0.1 > 1 ? "\($0.0) \($0.1)회" : $0.0 }.joined(separator: " · ")
    }
}

struct ReportList {
    static let days = 30
    var reports = [MacReport]()
    var date = Date()
    /// Folders macOS did not let this account read. Their reports are missing, not zero.
    var deniedFolders = 0
    var unreadable = 0

    /// What an empty list of a shorter period may say. Older reports can exist, and some may not be readable.
    static func note(_ list: Self?) -> String {
        guard let list else { return "macOS 보고서 확인 중…" }
        let older = list.reports.isEmpty ? "최근 \(days)일 동안 읽은 오류 보고서가 없습니다." : "이전 오류는 Mac 진단의 오류 기록에서 확인하세요."
        return older + (list.deniedFolders > 0 || list.unreadable > 0 ? " 읽지 못한 보고서가 있습니다." : "")
    }

    static let folders = [userHome.appendingPathComponent("Library/Logs/DiagnosticReports"),
                          URL(fileURLWithPath: "/Library/Logs/DiagnosticReports")]

    static func read(_ folders: [URL] = folders, now: Date = Date(),
                     resolve: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) -> Self {
        var list = Self(date: now), files = [URL]()
        for folder in folders {
            do {
                files += try fm.contentsOfDirectory(atPath: folder.path).map(folder.appendingPathComponent)
            } catch CocoaError.fileReadNoSuchFile { continue }
            catch { list.deniedFolders += 1; continue }
            // macOS moves reports here after sending them to Apple.
            let retired = folder.appendingPathComponent("Retired")
            files += ((try? fm.contentsOfDirectory(atPath: retired.path)) ?? []).map(retired.appendingPathComponent)
        }
        let types: Set = ["ips", "panic", "diag", "hang", "spin", "shutdownStall"]
        let oldest = now.addingTimeInterval(-Double(days) * 86400)
        var seen = Set<String>()
        let recent = files.filter { file in
            guard types.contains(file.pathExtension), let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.contentModificationDate ?? now >= oldest else { return false }
            return seen.insert(file.lastPathComponent).inserted
        }
        for result in parallelMap(recent, { file -> MacReport.Parsed in
            guard let data = contents(file) else { return .unreadable }
            return MacReport.parse(file, data, resolve: resolve)
        }) {
            switch result {
            case let .report(report): if report.date >= oldest && report.date <= now { list.reports.append(report) }
            case .unreadable: list.unreadable += 1
            case .ignored: break
            }
        }
        list.reports.sort { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
        return list
    }

    /// Text reports put every field used here at the top, followed by samples that can take megabytes.
    private static func contents(_ file: URL) -> Data? {
        if file.pathExtension == "ips" { return try? Data(contentsOf: file, options: .mappedIfSafe) }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 65536) ?? Data()
    }

    func groups(_ sections: Set<MacReport.Section>) -> [ReportGroup] {
        Dictionary(grouping: reports.filter { sections.contains($0.section) }, by: \.key).values.map(ReportGroup.init)
            .sorted { $0.latest.date != $1.latest.date ? $0.latest.date > $1.latest.date : $0.id < $1.id }
    }

    /// The same process failing over and over is one line in the timeline.
    static func activity(_ reports: [MacReport]) -> [ActivityRow] {
        var rows = [ActivityRow]()
        for same in Dictionary(grouping: reports, by: { $0.key + "-" + $0.label }).values {
            var burst = [MacReport]()
            func close() {
                guard let last = burst.last else { return }
                let name = last.app.map(MacReport.title) ?? last.name
                let detail = burst.count > 1 ? "\(burst.count)회 · " + burst[0].date.formatted(.dateTime.hour().minute()) + "부터" :
                    [last.component, last.detail.isEmpty ? nil : last.detail].compactMap { $0 }.joined(separator: " · ")
                rows.append(ActivityRow(last.date, .report, last.section == .mac ? last.label : name + " · " + last.label,
                                        detail.isEmpty ? "macOS 보고서" : detail, .diagnosis))
            }
            for report in same.sorted(by: { $0.date < $1.date }) {
                if let last = burst.last, report.date.timeIntervalSince(last.date) > 600 { close(); burst = [] }
                burst.append(report)
            }
            close()
        }
        return rows
    }
}
