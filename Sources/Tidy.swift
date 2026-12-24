import CryptoKit
import Darwin
import Foundation

// Folder tidying: identical files, loose files sorted into folders, and older versions of a document.
// Files are only moved to the Trash or renamed within one disk, never overwritten and never deleted.

enum TidyTab: String, CaseIterable { case large = "큰 파일", duplicates = "중복 파일", sort = "자동 분류", versions = "버전 정리" }

struct TidyFile: Identifiable {
    let url: URL
    let stamp: Stamp
    var size: Int64
    let dataless: Bool // An iCloud placeholder: reading it would download the file.
    var used: Date? = nil     // When it was last opened, if Spotlight knows
    var allocated: Int64 = 0  // Space on disk. Virtual disks claim far more than they use.
    var links = 1      // Hard links. Trashing one name of several frees nothing.
    let root: URL
    let id: String     // The path, kept: lists look every file up by it on each redraw.
    init(url: URL, stamp: Stamp, size: Int64, dataless: Bool, used: Date? = nil, allocated: Int64 = 0, links: Int = 1, root: URL) {
        self.url = url; self.stamp = stamp; self.size = size; self.dataless = dataless
        self.used = used; self.allocated = allocated; self.links = links; self.root = root
        id = url.path
    }
    var name: String { url.lastPathComponent }
    var folder: URL { url.deletingLastPathComponent() }
    var modified: Date { Date(timeIntervalSince1970: TimeInterval(stamp.seconds)) }
    /// A file written in the last ten minutes may still be downloading or open in an editor.
    var recent: Bool { modified > Date().addingTimeInterval(-600) }
}

enum KeepPolicy: String, CaseIterable, Codable {
    case place = "다운로드 밖의 파일", oldest = "가장 먼저 수정한 파일", newest = "가장 최근에 수정한 파일", shortest = "경로가 가장 짧은 파일"
}
enum VersionAction: String, CaseIterable, Codable {
    case backupHere = "같은 폴더의 백업 폴더로", backupCentral = "지정한 백업 폴더로", trash = "휴지통으로"
}

enum LargeOrder: String, CaseIterable, Codable {
    case size = "큰 순", unused = "오래 안 연 순"
    /// Files never opened come first when looking for what is no longer needed.
    func arrange(_ groups: [TidyGroup]) -> [TidyGroup] {
        let keyed = groups.compactMap { group in group.files.first.map { (group, $0.used ?? .distantPast, $0.size) } }
        return keyed.sorted { a, b in
            if self == .unused, a.1 != b.1 { return a.1 < b.1 }
            return a.2 != b.2 ? a.2 > b.2 : a.0.id < b.0.id
        }.map(\.0)
    }
}

/// File kinds a person would name. Rules pick one from a menu instead of typing extensions.
enum FileKind: String, CaseIterable, Codable {
    case image = "이미지", video = "동영상", audio = "음악", document = "문서", sheet = "표·발표", archive = "압축 파일", installer = "설치 파일", code = "코드"
    var extensions: Set<String> {
        switch self {
        case .image: return ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "svg", "psd", "ai", "dng", "cr2", "cr3", "nef", "arw", "raw"]
        case .video: return ["mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv"]
        case .audio: return ["mp3", "m4a", "aac", "wav", "flac", "aif", "aiff", "ogg"]
        case .document: return ["pdf", "doc", "docx", "hwp", "hwpx", "txt", "rtf", "md", "pages", "odt", "epub"]
        case .sheet: return ["xls", "xlsx", "csv", "numbers", "ppt", "pptx", "key", "ods", "odp"]
        case .archive: return ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]
        case .installer: return ["dmg", "pkg", "mpkg", "iso"]
        case .code: return ["swift", "py", "js", "ts", "json", "html", "css", "sh", "java", "kt", "c", "cpp", "h", "go", "rs", "rb", "yml", "yaml", "xml", "sql"]
        }
    }
    static func of(_ ext: String) -> FileKind? { allCases.first { $0.extensions.contains(ext.lowercased()) } }
}

/// What a rule looks at while it decides, read only when a condition or folder step needs it.
final class FileContext {
    let file: TidyFile
    var word: String?   // The word from the user's list that matched, for a folder step
    private var sourceList: [String]?
    private var fetched = false
    private var createdDate: Date?, addedDate: Date?, tagList: [String]?
    private var nameDateValue: Date??
    init(_ file: TidyFile, sources: [String]? = nil, created: Date? = nil, added: Date? = nil, tags: [String]? = nil) {
        self.file = file
        sourceList = sources
        if created != nil || added != nil || tags != nil { fetched = true; createdDate = created; addedDate = added; tagList = tags ?? [] }
    }
    var sources: [String] {
        if sourceList == nil { sourceList = downloadSources(file.url) }
        return sourceList!
    }
    private func fetch() {
        guard !fetched else { return }
        fetched = true
        let v = try? file.url.resourceValues(forKeys: [.creationDateKey, .addedToDirectoryDateKey, .tagNamesKey])
        createdDate = v?.creationDate
        addedDate = v?.addedToDirectoryDate
        tagList = v?.tagNames ?? []
    }
    var created: Date? { fetch(); return createdDate }
    /// When the file arrived in its folder: for Downloads, when it was downloaded.
    var added: Date? { fetch(); return addedDate ?? createdDate }
    var tags: [String] { fetch(); return tagList ?? [] }
    var nameDate: Date? {
        if nameDateValue == nil { nameDateValue = .some(dateInName(file.name)) }
        return nameDateValue!
    }
    var site: String? {
        for s in sources {
            if let host = URL(string: s)?.host, !host.isEmpty { return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        }
        return nil
    }
    func date(_ source: DateSource) -> Date? {
        switch source {
        case .modified: return file.modified
        case .created: return created
        case .added: return added
        case .inName: return nameDate
        }
    }
}

/// Tried in this order. Six digits alone are YYMMDD first: "200512" is 12 May 2020, and "191105" is no month of 1911.
private let nameDatePatterns = [
    #"(?<!\d)((?:19|20)?\d{2})년 ?(1[0-2]|0?[1-9])월(?: ?([12]\d|3[01]|0?[1-9])일)?"#,
    #"(?<!\d)((?:19|20)\d{2})[-_.] ?(1[0-2]|0?[1-9])[-_.] ?([12]\d|3[01]|0?[1-9])(?!\d)"#,
    #"(?<!\d)(?!\d{6}(?!\d))((?:19|20)\d{2})[-_. ]?(0[1-9]|1[0-2])(?:[-_. ]?(0[1-9]|[12]\d|3[01]))?(?!\d)"#,
    #"(?<!\d)(\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?!\d)"#,
    #"(?<!\d)((?:19|20)\d{2})(0[1-9]|1[0-2])(?!\d)"#,
].map { try! NSRegularExpression(pattern: $0) }
/// "견적서_20261208.pdf", "회의록 2026-12.docx", "보고서 261208.hwp", "급여 2026년 12월.pdf". The first date found wins.
func dateInName(_ name: String) -> Date? {
    let stem = (name.precomposedStringWithCanonicalMapping as NSString).deletingPathExtension
    let range = NSRange(stem.startIndex..., in: stem)
    let calendar = Calendar(identifier: .gregorian)
    for pattern in nameDatePatterns {
        guard let m = pattern.firstMatch(in: stem, range: range) else { continue }
        func group(_ n: Int) -> Int? { n < m.numberOfRanges ? Range(m.range(at: n), in: stem).flatMap { Int(stem[$0]) } : nil }
        guard var year = group(1), let month = group(2) else { continue }
        if year < 100 { year += 2000 + year > calendar.component(.year, from: Date()) + 10 ? 1900 : 2000 }
        let parts = DateComponents(calendar: calendar, year: year, month: month, day: group(3) ?? 1, hour: 12)
        if parts.isValidDate, let date = parts.date { return date }
    }
    return nil
}

/// One line of a rule: "종류 · 이미지 · 이다", "이름 · 견적서 · 포함한다", "크기 · 100 MB · 이상".
/// Text values are plain words; a comma separates alternatives. No patterns to learn.
enum RuleField: String, CaseIterable, Codable {
    case any = "모든 파일", kind = "종류", ext = "확장자", name = "이름", nameDate = "이름 속 날짜", size = "크기",
         age = "수정한 지", created = "만든 지", added = "받은 지", source = "받은 곳", tag = "Finder 태그"
    var ops: [RuleOp] {
        switch self {
        case .any: return [.is]
        case .kind, .ext: return [.is, .isNot]
        case .name: return [.contains, .prefix, .suffix, .is, .lacks]
        case .nameDate: return [.exists, .missing]
        case .size, .age, .created, .added: return [.over, .under]
        case .source: return [.contains, .lacks, .exists, .missing]
        case .tag: return [.is, .isNot, .exists, .missing]
        }
    }
    var unit: String? {
        switch self {
        case .size: return "MB"
        case .age, .created, .added: return "일"
        default: return nil
        }
    }
    var hint: String {
        switch self {
        case .ext: return "pdf, hwp"
        case .name: return "견적, 계약, 회의록"
        case .source: return "kakao, mail.naver.com"
        case .tag: return "빨간색, 중요"
        default: return ""
        }
    }
    var help: String {
        switch self {
        case .added: return "다운로드 폴더라면 내려받은 날부터 센 날수입니다."
        case .nameDate: return "'견적서_20261208', '회의록 2026-12', '급여 2026년 12월'처럼 이름에 날짜가 있는지 확인합니다."
        case .source: return "Safari·Chrome·메일이 파일에 남긴 내려받은 주소를 확인합니다."
        case .any: return "다른 규칙에 걸리지 않은 파일을 모두 고릅니다. 목록 아래쪽에 두세요."
        default: return ""
        }
    }
}
enum RuleOp: String, CaseIterable, Codable {
    case `is` = "이다", isNot = "아니다", contains = "포함한다", lacks = "포함하지 않는다", prefix = "로 시작한다", suffix = "로 끝난다",
         over = "이상", under = "미만", exists = "있다", missing = "없다"
    var needsValue: Bool { self != .exists && self != .missing }
}
/// A word list split once. A rule reads its list for every file it looks at, and a pasted list can hold hundreds of words.
private final class WordLists: @unchecked Sendable {
    static let shared = WordLists()
    private let lock = NSLock()
    private var lists = [String: (raw: [String], lower: [String])]()
    func of(_ text: String) -> (raw: [String], lower: [String]) {
        lock.lock(); defer { lock.unlock() }
        if let known = lists[text] { return known }
        let raw = text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping }.filter { !$0.isEmpty }
        let made = (raw, raw.map { $0.lowercased() })
        if lists.count >= 64 { lists.removeAll() } // Each keystroke in a rule is a new list.
        lists[text] = made
        return made
    }
}
struct RuleCondition: Codable, Identifiable, Equatable {
    var id = UUID()
    var field: RuleField
    var op: RuleOp
    var text = ""
    var number = 0.0
    init(_ field: RuleField, _ op: RuleOp, _ text: String = "", number: Double = 0) {
        self.field = field
        self.op = op
        self.text = text
        self.number = number
    }
    /// The words as typed, composed, for folder names.
    var rawWords: [String] { WordLists.shared.of(text).raw }
    var words: [String] { WordLists.shared.of(text).lower }
    /// Whether a match tells which of the words was found, for a folder named after it.
    var givesWord: Bool { [.name, .source, .tag].contains(field) && op.needsValue && op != .lacks && op != .isNot && !words.isEmpty }
    /// Adds words to a list, splitting pasted text on commas, lines, tabs and semicolons and dropping repeats.
    static func adding(_ new: String, to text: String) -> String {
        var seen = Set<String>(), out = [String]()
        let all = (text + "," + new).components(separatedBy: CharacterSet(charactersIn: ",;\t\n\r"))
        for w in all.map({ $0.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping }) where !w.isEmpty && seen.insert(w.lowercased()).inserted {
            out.append(w)
        }
        return out.joined(separator: ", ")
    }
    static func removing(_ word: String, from text: String) -> String {
        RuleCondition(.name, .contains, text).rawWords.filter { $0.lowercased() != word.lowercased() }.joined(separator: ", ")
    }
    func matches(_ ctx: FileContext) -> Bool {
        guard field.ops.contains(op), number.isFinite, number >= 0 else { return false }
        let f = ctx.file
        let ext = f.url.pathExtension.lowercased()
        let name = f.name.lowercased().precomposedStringWithCanonicalMapping, stem = (name as NSString).deletingPathExtension
        /// The first of the user's words that `test` accepts, remembered for a folder step.
        let words = self.words
        func hit(_ test: (String) -> Bool) -> Bool {
            guard let i = words.firstIndex(where: test) else { return false }
            if ctx.word == nil { ctx.word = rawWords[i] }
            return true
        }
        func days(_ date: Date?) -> Bool {
            guard let date else { return false }
            let d = Date().timeIntervalSince(date) / 86400
            return op == .under ? d < number : d >= number
        }
        switch field {
        case .any: return true
        case .kind:
            guard let kind = FileKind(rawValue: text) else { return false }
            let found = kind.extensions.contains(ext)
            return op == .isNot ? !found : found
        case .ext:
            let extensions = words.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
            guard !extensions.isEmpty else { return false }
            let found = extensions.contains(ext)
            return op == .isNot ? !found : found
        case .name:
            switch op {
            case .prefix: return hit { name.hasPrefix($0) }
            case .suffix: return hit { stem.hasSuffix($0) || name.hasSuffix($0) }
            case .is: return hit { stem == $0 || name == $0 }
            case .lacks: return !words.isEmpty && !words.contains { name.contains($0) }
            default: return hit { name.contains($0) }
            }
        case .nameDate: return (ctx.nameDate != nil) == (op == .exists)
        case .size:
            let bytes = number * 1_000_000
            return op == .under ? Double(f.size) < bytes : Double(f.size) >= bytes
        case .age: return days(f.modified)
        case .created: return days(ctx.created)
        case .added: return days(ctx.added)
        case .source:
            let list = ctx.sources.map { $0.lowercased() }
            switch op {
            case .exists: return !list.isEmpty
            case .missing: return list.isEmpty
            case .lacks: return !words.isEmpty && !list.contains { s in words.contains { s.contains($0) } }
            default: return hit { w in list.contains { $0.contains(w) } }
            }
        case .tag:
            let tags = ctx.tags.map { $0.lowercased().precomposedStringWithCanonicalMapping }
            switch op {
            case .exists: return !tags.isEmpty
            case .missing: return tags.isEmpty
            case .isNot: return !words.isEmpty && !words.contains { tags.contains($0) }
            default: return hit { tags.contains($0) }
            }
        }
    }
}
/// The web addresses Safari, Chrome and Mail record on a download.
func downloadSources(_ url: URL) -> [String] {
    let key = "com.apple.metadata:kMDItemWhereFroms"
    let size = getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW)
    guard size > 0, size < 1 << 20 else { return [] }
    var data = Data(count: size)
    let read = data.withUnsafeMutableBytes { getxattr(url.path, key, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
    guard read == size else { return [] }
    return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
}

/// Words that recur in the files being sorted, so a rule's word list is picked rather than typed.
struct WordCount: Identifiable, Equatable {
    let word: String
    let count: Int // How many files have it
    var id: String { word.lowercased() }
}
enum WordSuggestions {
    /// Marks that say nothing about what a file is about.
    static let filler: Set<String> = ["copy", "final", "fin", "최종", "최최종", "진짜최종", "수정", "수정본", "사본", "복사본", "screenshot", "screen", "shot",
                                      "스크린샷", "img", "image", "scan", "untitled", "제목", "없음", "new", "file", "download", "다운로드", "pdf", "the", "and"]
    private static let separators = CharacterSet(charactersIn: "_-.()[]{}·,+~!@#&=;'\"").union(.whitespaces)
    /// Parts of file names, counted once per file. Mostly-number parts ("2026년", "v2") and filler are left out.
    static func names(_ names: [String]) -> [WordCount] {
        var lists = [[String]]()
        for name in names {
            let stem = (name.precomposedStringWithCanonicalMapping as NSString).deletingPathExtension
            lists.append(stem.components(separatedBy: separators).filter { w in
                let letters = w.filter(\.isLetter).count, digits = w.filter(\.isNumber).count
                return w.count >= 2 && w.count <= 30 && letters > digits && !filler.contains(w.lowercased())
            })
        }
        return count(lists)
    }
    static func sites(_ files: [FileContext]) -> [WordCount] { count(files.map { $0.site.map { [$0] } ?? [] }) }
    static func tags(_ files: [FileContext]) -> [WordCount] { count(files.map(\.tags)) }
    static func extensions(_ files: [FileContext]) -> [WordCount] {
        count(files.map { f in f.file.url.pathExtension.isEmpty ? [] : [f.file.url.pathExtension.lowercased()] })
    }
    private static func count(_ lists: [[String]]) -> [WordCount] {
        var counts = [String: Int](), shown = [String: String]()
        for list in lists {
            var seen = Set<String>()
            for w in list where seen.insert(w.lowercased()).inserted {
                counts[w.lowercased(), default: 0] += 1
                if shown[w.lowercased()] == nil { shown[w.lowercased()] = w }
            }
        }
        return counts.map { WordCount(word: shown[$0.key]!, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.word.localizedStandardCompare($1.word) == .orderedAscending }
    }
}

enum DateSource: String, CaseIterable, Codable { case modified = "수정한 날", created = "만든 날", added = "받은 날", inName = "이름 속 날짜" }
enum DateStyle: String, CaseIterable, Codable {
    case year = "2026", yearMonth = "2026-12", day = "2026-12-08", compact = "202612", korean = "2026년 12월",
         koreanDay = "2026년 12월 8일", quarter = "2026년 4분기", nested = "2026 › 12"
    func parts(_ date: Date) -> [String] {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let y = c.year ?? 0, m = c.month ?? 1, d = c.day ?? 1
        let mm = String(format: "%02d", m), dd = String(format: "%02d", d)
        switch self {
        case .year: return ["\(y)"]
        case .yearMonth: return ["\(y)-\(mm)"]
        case .day: return ["\(y)-\(mm)-\(dd)"]
        case .compact: return ["\(y)\(mm)"]
        case .korean: return ["\(y)년 \(m)월"]
        case .koreanDay: return ["\(y)년 \(m)월 \(d)일"]
        case .quarter: return ["\(y)년 \((m - 1) / 3 + 1)분기"]
        case .nested: return ["\(y)", mm]
        }
    }
}
/// One level of the folder a rule builds: "거래처" › "문서" › "2026-12".
enum SegmentKind: String, CaseIterable, Codable {
    case text = "직접 입력", word = "조건에 맞은 단어", namePart = "이름의 일부", kind = "파일 종류", ext = "확장자", date = "날짜", site = "받은 사이트", rule = "규칙 이름"
    var help: String {
        switch self {
        case .text: return ""
        case .word: return "이름·받은 곳·태그 조건에서 맞은 단어 (예: 거래처 이름)"
        case .namePart: return ""
        case .kind: return "이미지, 문서, 표·발표…"
        case .ext: return "PDF, HWP…"
        case .date: return ""
        case .site: return "mail.naver.com 같은 내려받은 사이트"
        case .rule: return "이 규칙의 이름"
        }
    }
}
struct FolderSegment: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: SegmentKind
    var text = ""
    var separator = "_"
    var position = 1            // 1, 2, 3; 0 is the last part
    var dateSource = DateSource.modified
    var dateStyle = DateStyle.yearMonth
    init(_ kind: SegmentKind, text: String = "") {
        self.kind = kind
        self.text = text
    }
    static let separators = ["_", "-", "공백", "."]
    /// A folder name made from a file's own text: no "/", ":" or leading dot, at most 80 characters.
    static func clean(_ value: String) -> String? {
        var v = value.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while v.hasPrefix(".") { v.removeFirst() }
        v = String(v.prefix(80)).trimmingCharacters(in: .whitespaces)
        return safeComponent(v) ? v : nil
    }
    /// The folder names this step gives for a file, or nil when the file has no such value.
    func resolve(_ ctx: FileContext, rule: String) -> [String]? {
        let f = ctx.file
        switch kind {
        case .text:
            let parts = text.split(separator: "/").map { Self.clean(String($0)) }
            return parts.isEmpty || parts.contains(nil) ? nil : parts.compactMap { $0 }
        case .word: return ctx.word.flatMap(Self.clean).map { [$0] }
        case .namePart:
            let stem = (f.name.precomposedStringWithCanonicalMapping as NSString).deletingPathExtension
            let parts = stem.components(separatedBy: separator == "공백" ? " " : separator).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard parts.count >= 2 else { return nil } // No separator: the whole name is not a folder.
            guard position >= 0 else { return nil }
            let i = position == 0 ? parts.count - 1 : position - 1
            return parts.indices.contains(i) ? Self.clean(parts[i]).map { [$0] } : nil
        case .kind: return [FileKind.of(f.url.pathExtension)?.rawValue ?? "기타"]
        case .ext:
            let ext = f.url.pathExtension.uppercased()
            return ext.isEmpty ? nil : Self.clean(ext).map { [$0] }
        case .date: return ctx.date(dateSource).map(dateStyle.parts)
        case .site: return ctx.site.flatMap(Self.clean).map { [$0] }
        case .rule: return Self.clean(rule).map { [$0] }
        }
    }
}

/// "If [all | any] of these conditions hold, move the file into this folder."
/// Rules are tried top to bottom and the first that places a file wins, so order is priority.
struct SortRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var on = true
    var matchAll = true
    var conditions: [RuleCondition]
    var segments: [FolderSegment]  // Folder levels inside the sorted folder, or inside `destination`
    var destination: String?       // A folder the user chose; it has to be on the same disk
    init(name: String, conditions: [RuleCondition], segments: [FolderSegment], on: Bool = true, matchAll: Bool = true) {
        self.name = name
        self.conditions = conditions
        self.segments = segments
        self.on = on
        self.matchAll = matchAll
    }
    init(name: String, conditions: [RuleCondition], folder: String, on: Bool = true, matchAll: Bool = true) {
        self.init(name: name, conditions: conditions, segments: [FolderSegment(.text, text: folder)], on: on, matchAll: matchAll)
    }
    private enum CodingKeys: String, CodingKey { case id, name, on, matchAll, conditions, segments, destination, folder, byMonth }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "규칙"
        on = (try? c.decode(Bool.self, forKey: .on)) ?? true
        matchAll = (try? c.decode(Bool.self, forKey: .matchAll)) ?? true
        conditions = (try? c.decode([RuleCondition].self, forKey: .conditions)) ?? []
        destination = try? c.decodeIfPresent(String.self, forKey: .destination)
        if let saved = try? c.decode([FolderSegment].self, forKey: .segments) {
            segments = saved
        } else {
            // Rules saved before folder steps had one folder name and a month switch.
            let folder = (try? c.decode(String.self, forKey: .folder)) ?? ""
            segments = folder.isEmpty ? [] : [FolderSegment(.text, text: folder)]
            if (try? c.decode(Bool.self, forKey: .byMonth)) == true { segments.append(FolderSegment(.date)) }
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(on, forKey: .on)
        try c.encode(matchAll, forKey: .matchAll); try c.encode(conditions, forKey: .conditions)
        try c.encode(segments, forKey: .segments); try c.encodeIfPresent(destination, forKey: .destination)
    }
    /// A rule with no conditions matches nothing, so an unfinished rule never moves everything.
    func matches(_ ctx: FileContext) -> Bool {
        guard on, !conditions.isEmpty else { return false }
        ctx.word = nil
        return matchAll ? conditions.allSatisfy { $0.matches(ctx) } : conditions.contains { $0.matches(ctx) }
    }
    /// The folder levels for a file. Nil when a step has no value for it, and the next rule gets the file.
    func path(_ ctx: FileContext) -> [String]? {
        var parts = [String]()
        for segment in segments {
            guard let p = segment.resolve(ctx, rule: name) else { return nil }
            parts += p
        }
        return parts.isEmpty && destination == nil ? nil : parts
    }
    var usesWord: Bool { segments.contains { $0.kind == .word } }
    static var standard: [SortRule] {
        [SortRule(name: "스크린샷", conditions: [RuleCondition(.name, .prefix, "스크린샷, Screenshot, Screen Shot")], folder: "스크린샷")]
            + FileKind.allCases.map { SortRule(name: $0.rawValue, conditions: [RuleCondition(.kind, .is, $0.rawValue)], folder: $0.rawValue, on: $0 != .code) }
    }
}
enum RuleTemplate: String, CaseIterable {
    case business = "거래처·프로젝트별", prefix = "이름 앞부분으로", site = "받은 사이트별", date = "받은 달별", blank = "빈 규칙"
    var help: String {
        switch self {
        case .business: return "이름에 등록한 단어(거래처·프로젝트명)마다 폴더를 만듭니다"
        case .prefix: return "'거래처_견적서.pdf'는 '거래처' 폴더로"
        case .site: return "내려받은 사이트 이름의 폴더로"
        case .date: return "받은 달 폴더로. 목록 맨 아래에 추가합니다"
        case .blank: return "조건과 폴더를 직접 고르기"
        }
    }
    var rule: SortRule {
        switch self {
        case .business:
            return SortRule(name: "거래처·프로젝트별", conditions: [RuleCondition(.name, .contains)], segments: [FolderSegment(.word), FolderSegment(.kind)])
        case .prefix:
            return SortRule(name: "이름 앞부분", conditions: [RuleCondition(.name, .contains, "_")], segments: [FolderSegment(.namePart)])
        case .site:
            return SortRule(name: "받은 사이트", conditions: [RuleCondition(.source, .exists)], segments: [FolderSegment(.site)])
        case .date:
            var month = FolderSegment(.date)
            month.dateSource = .added
            return SortRule(name: "받은 달", conditions: [RuleCondition(.any, .is)], segments: [month])
        case .blank:
            return SortRule(name: "새 규칙", conditions: [RuleCondition(.name, .contains)], segments: [FolderSegment(.text, text: "새 폴더")])
        }
    }
}

/// Saved as JSON in UserDefaults (`tidySettings`). Every field falls back on its own so one bad value keeps the rest.
struct TidySettings: Codable, Equatable {
    var off: [String] = []          // Folders the user turned off
    var extra: [String] = []        // Folders the user added
    var sortTargets: [String] = []  // Folders whose loose files are sorted
    var rules = SortRule.standard
    var others = false              // Files no rule matches go to "기타"
    var minimum: Int64 = 1_000_000
    var largeMinimum: Int64 = 500_000_000
    var largeOrder = LargeOrder.size
    var keep = KeepPolicy.place
    var versionKeep = 1
    var versionAction = VersionAction.backupHere
    var versionWords = ["final", "fin", "최종", "최최종", "진짜최종", "수정", "수정본"]
    var backupName = "이전 버전"
    var central: String?
    var autoSort = 0                // Hours between automatic sorting runs; 0 sorts only when asked
    var lastAuto: Date?
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        let d = TidySettings()
        off = value(.off, d.off); extra = value(.extra, d.extra); sortTargets = value(.sortTargets, d.sortTargets)
        rules = value(.rules, d.rules); others = value(.others, d.others)
        largeMinimum = max(1_000_000, value(.largeMinimum, d.largeMinimum)); largeOrder = value(.largeOrder, d.largeOrder)
        minimum = value(.minimum, d.minimum); keep = value(.keep, d.keep)
        versionKeep = max(1, value(.versionKeep, d.versionKeep)); versionAction = value(.versionAction, d.versionAction)
        versionWords = value(.versionWords, d.versionWords)
        backupName = value(.backupName, d.backupName); central = value(.central, d.central)
        autoSort = max(0, value(.autoSort, d.autoSort)); lastAuto = value(.lastAuto, d.lastAuto)
    }
    static let autoChoices = [0, 1, 6, 24]
    static func autoLabel(_ hours: Int) -> String { hours == 0 ? "끔 · 직접 실행" : hours == 24 ? "하루마다" : "\(hours)시간마다" }
    /// Whether an automatic run is due. It needs a folder and waits for the chosen interval.
    func autoDue(_ now: Date = Date()) -> Bool {
        guard autoSort > 0, !sortTargets.isEmpty else { return false }
        guard let elapsed = lastAuto.map(now.timeIntervalSince) else { return true }
        return elapsed < 0 || elapsed >= Double(autoSort) * 3600 - 300 // A clock that was ahead must not hold it up.
    }
    var backupNameValid: Bool { safeComponent(backupName) }
    var versions: VersionMatcher { VersionMatcher(words: versionWords) }

    func needsRescan(_ tab: TidyTab, since old: Self) -> Bool {
        if tab == .sort { return sortTargets != old.sortTargets || rules != old.rules || others != old.others }
        if tab == .large { return off != old.off || extra != old.extra || largeMinimum != old.largeMinimum }
        if off != old.off || extra != old.extra || backupName != old.backupName || central != old.central { return true }
        return tab == .duplicates ? minimum != old.minimum : versionWords != old.versionWords
    }
}

/// Finds the document a file name is a version of: "보고서 v2.docx" and "보고서_최종.docx" both give "보고서.docx".
/// Built in: "(1)", "copy", "복사본", "v2". The words ("최종", "final") are the user's.
/// Dates are not version marks: "회의록 0105" and "회의록 0112" are different meetings. Photos, video and music are left out.
struct VersionMatcher {
    struct Name { let key: String; let marked: Bool }
    private let patterns: [NSRegularExpression]
    private static let media = FileKind.image.extensions.union(FileKind.video.extensions).union(FileKind.audio.extensions)
    init(words: [String]) {
        let clean = words.map { $0.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping }.filter { !$0.isEmpty }
        let latin = clean.filter { $0.allSatisfy(\.isASCII) }.map(NSRegularExpression.escapedPattern(for:))
        let other = clean.filter { !$0.allSatisfy(\.isASCII) }.map(NSRegularExpression.escapedPattern(for:))
        var list = [#"\s*\(\d{1,3}\)$"#, #"(?:[\s_-]+copy|[\s_-]*(?:복사본|사본))(?:\s*\d{1,3})?$"#,
                    #"[\s_-]+(?:v|ver\.?|version|rev\.?)\s?\d{1,3}(?:[._]\d{1,3}){0,2}$"#]
        let all = (latin + other).joined(separator: "|")
        if !all.isEmpty { list.append(#"\s*\((?:"# + all + #")(?:\s?\d{1,3})?\)$"#) }
        // English words need a separator ("Seafinal" is not "Sea"); Korean is often written attached ("보고서최종").
        if !latin.isEmpty { list.append(#"[\s_-]+(?:"# + latin.joined(separator: "|") + #")(?:\s?\d{1,3})?$"#) }
        if !other.isEmpty { list.append(#"[\s_-]*(?:"# + other.joined(separator: "|") + #")(?:\s?\d{1,3})?$"#) }
        patterns = list.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }
    func name(_ fileName: String) -> Name? {
        // macOS hands back Korean names decomposed (NFD); the patterns are composed.
        let fileName = fileName.precomposedStringWithCanonicalMapping
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard !Self.media.contains(ext) else { return nil }
        var stem = (fileName as NSString).deletingPathExtension
        var marked = false
        while true {
            let range = NSRange(stem.startIndex..., in: stem)
            guard let hit = patterns.lazy.compactMap({ $0.firstMatch(in: stem, range: range) }).first,
                  let r = Range(hit.range, in: stem), r.lowerBound > stem.startIndex else { break }
            stem = String(stem[..<r.lowerBound])
            marked = true
        }
        let key = stem.trimmingCharacters(in: .whitespaces).lowercased()
        guard key.contains(where: \.isLetter) else { return nil }
        return Name(key: key + "." + ext, marked: marked)
    }
}

/// Files that belong together: copies with the same content, versions of one document, or files bound for one folder.
struct TidyGroup: Identifiable {
    let id: String
    let title: String
    var files: [TidyFile]
    var keep: Set<String> = []
    var digest: String?   // duplicates
    var key: String?      // versions
    var destination: URL? // sorting
    var removable: [TidyFile] { files.filter { !keep.contains($0.id) } }
    var keepers: [TidyFile] { files.filter { keep.contains($0.id) } }
}

enum TidyCheck {
    case large(minimum: Int64)
    case duplicate(keeper: TidyFile, digest: String)
    case version(keeper: TidyFile, key: String)
    case sort(destination: URL)
}
enum TidyAction: Equatable { case trash, move(URL) } // move: the folder the file goes into
struct TidyItem: Identifiable {
    let file: TidyFile
    let check: TidyCheck
    let action: TidyAction
    var id: String { file.id }
}
struct TidyReview: Identifiable {
    let id = UUID()
    let tab: TidyTab
    let items: [TidyItem]
}
struct TidyMove: Codable {
    let from: String
    let to: String
    let device: Int32
    let inode: UInt64
    let seconds: Int
    let nanos: Int
    func matches(_ s: Stamp) -> Bool { s.device == device && s.inode == inode && s.seconds == seconds && s.nanos == nanos }
}
struct TidyReport {
    var trashed: [String] = []
    var moved: [TidyMove] = []
    var failed: [String] = []
}
/// Moves that can be put back, newest batch last. Each run, by hand or automatic, is one batch.
struct TidyBatch: Codable {
    var date: Date
    var auto: Bool
    var moves: [TidyMove]
}
struct TidyLog: Codable {
    var batches: [TidyBatch] = []
    private(set) var readError: String?
    private enum CodingKeys: CodingKey { case batches }
    static let limit = 20
    static var storage: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DachsHouse/tidy-log-v1.json")
    }
    static func read(from url: URL = storage) -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
        catch { return Self(readError: error.localizedDescription) }
    }
    func write(to url: URL = storage) throws {
        guard readError == nil else { throw HouseError("기존 기록을 읽지 못해 원본을 그대로 두었습니다.") }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
    mutating func add(_ batch: TidyBatch) {
        guard !batch.moves.isEmpty else { return }
        batches.append(batch)
        if batches.count > Self.limit { batches.removeFirst(batches.count - Self.limit) }
    }
    /// Puts files back in reverse order. A file changed since the move, or a name taken again, stays where it is.
    static func undo(_ moves: [TidyMove], rename: (URL, URL) throws -> Void = renameExclusive) -> (restored: [TidyMove], failed: [String]) {
        var restored = [TidyMove](), failed = [String]()
        for m in moves.reversed() {
            let at = URL(fileURLWithPath: m.to), back = URL(fileURLWithPath: m.from)
            guard let s = Stamp(m.to), s.regular, m.matches(s), physical(at) else { failed.append(shortPath(at) + "  ·  옮긴 뒤 바뀌었거나 사라졌습니다"); continue }
            let parent = back.deletingLastPathComponent()
            guard physical(parent), Stamp(parent.path)?.directory == true else { failed.append(shortPath(back) + "  ·  원래 폴더가 없거나 링크로 바뀌었습니다"); continue }
            guard Stamp(m.from) == nil else { failed.append(shortPath(back) + "  ·  원래 자리에 같은 이름이 생겼습니다"); continue }
            do { try rename(at, back); restored.append(m) } catch { failed.append(shortPath(at) + "  ·  " + error.localizedDescription) }
        }
        return (restored, failed)
    }
    /// What an undo leaves in the log: files still where the move put them, so undo can be tried again once their old
    /// name is free, and files a later batch moved on from there. Undo steps past a batch that could not be put back,
    /// so that later move can still be in the log. Dropping this one would lose the file's first place.
    static func unrestored(_ moves: [TidyMove], restored: [TidyMove], movedOn: Set<String>) -> [TidyMove] {
        moves.filter { m in
            !restored.contains { $0.from == m.from && $0.to == m.to } && (Stamp(m.to).map(m.matches) == true || movedOn.contains(m.to))
        }
    }
}

/// rename(2) that refuses to replace an existing name or to cross disks.
func renameExclusive(_ from: URL, _ to: URL) throws {
    guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else {
        let code = errno
        throw HouseError(code == EXDEV ? "다른 디스크로는 옮기지 않습니다" : String(cString: strerror(code)))
    }
}

/// Ends a scan whose result nobody will use. Only scans look at it: a move that has started always finishes.
final class TidyStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func set() { lock.lock(); stopped = true; lock.unlock() }
}

/// SHA-256 of the file's bytes, or of its first `limit` bytes. Nil when the path no longer is the scanned file, or the scan was stopped.
func contentDigest(_ file: TidyFile, limit: Int? = nil, stop: TidyStop? = nil) -> String? {
    // Opening a file iCloud evicted since the scan would start downloading it.
    var before = stat()
    guard lstat(file.url.path, &before) == 0, before.st_flags & 0x4000_0000 == 0 else { return nil }
    let fd = open(file.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    func unchanged() -> Bool {
        var s = stat()
        return fstat(fd, &s) == 0 && Stamp(info: s) == file.stamp && s.st_size == file.size &&
            s.st_nlink == 1 && s.st_flags & 0x4000_0000 == 0
    }
    guard unchanged() else { return nil }
    var hasher = SHA256()
    var remaining = limit ?? Int.max
    var buffer = [UInt8](repeating: 0, count: min(1 << 20, max(1, remaining)))
    while remaining > 0 {
        if stop?.isSet == true { return nil }
        let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, min($0.count, remaining)) }
        if n < 0 { if errno == EINTR { continue }; return nil }
        if n == 0 { break }
        buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        remaining -= n
    }
    guard unchanged() else { return nil }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

extension Layout {
    var standardTidyRoots: [URL] { ["Downloads", "Documents", "Desktop"].map { home.appendingPathComponent($0) } }
    /// Libraries other apps keep track of. Moving a file inside one breaks that app.
    private var protectedTrees: [String] {
        ["Library", "Applications", "Music/Music", "Music/iTunes", "Movies/TV", "Pictures/Photos Library.photoslibrary"]
            .map { home.appendingPathComponent($0).path }
    }
    private func isProtected(_ path: String) -> Bool {
        let key = path.lowercased()
        return protectedTrees.contains { key == $0.lowercased() || key.hasPrefix($0.lowercased() + "/") }
    }
    private func isManagedFolder(_ dir: URL) -> Bool {
        if dir.lastPathComponent.lowercased() == "node_modules" { return true }
        guard (try? dir.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { return true }
        return Stamp(dir.appendingPathComponent(".git").path) != nil || errno != ENOENT
    }
    /// Where a path sits, without touching the disk: inside home but not hidden or protected, or on an external disk.
    private func placeRefusal(_ path: String) -> String? {
        if path == home.path { return "홈 폴더 전체는 고를 수 없습니다. 그 안의 폴더를 고르세요" }
        if path.hasPrefix(home.path + "/") {
            if path.dropFirst(home.path.count + 1).split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return "숨김 폴더는 고를 수 없습니다" }
            return isProtected(path) ? "앱과 라이브러리가 쓰는 폴더입니다" : nil
        }
        if path.hasPrefix("/Volumes/") && path.split(separator: "/").count >= 2 {
            return path.split(separator: "/").dropFirst(2).contains(where: { $0.hasPrefix(".") }) ? "숨김 폴더는 고를 수 없습니다" : nil
        }
        return "홈 폴더 안이나 외장 디스크의 폴더만 고를 수 있습니다"
    }
    /// Why a folder cannot be tidied, or nil when it can.
    func tidyRefusal(_ url: URL) -> String? {
        var dir = url.standardizedFileURL
        if let reason = placeRefusal(dir.path) { return reason }
        guard Stamp(dir.path)?.directory == true else { return "폴더를 찾을 수 없습니다" }
        guard physical(url) else { return "링크로 된 폴더는 고를 수 없습니다" }
        // A folder selected directly must have the same exclusions as one reached by traversal.
        while dir.path != home.path && dir.path != "/Volumes" && dir.path != "/" {
            if isManagedFolder(dir) { return "앱 패키지나 개발 프로젝트 안은 정리하지 않습니다" }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    /// ExFAT and FAT cannot refuse to overwrite an existing file during a rename, so nothing is moved between folders there.
    static func canMoveSafely(in folder: URL) -> Bool {
        (try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeSupportsExclusiveRenamingKey]))?.volumeSupportsExclusiveRenaming != false
    }
    static let unsafeVolume = "이 디스크 형식(ExFAT·FAT)에서는 같은 이름의 파일을 덮어쓸 수 있어 옮기지 않습니다"
    static let otherVolume = "다른 디스크로는 옮기지 않습니다"
    /// Why nothing in `source` could be moved into a folder. A move is a rename, which stays within one disk.
    static func moveRefusal(into folder: URL, from source: [URL]) -> String? {
        guard canMoveSafely(in: folder) else { return unsafeVolume }
        let disks = Set(source.compactMap { Stamp($0.path)?.device })
        guard let disk = Stamp(folder.path)?.device, !disks.isEmpty, !disks.contains(disk) else { return nil }
        return otherVolume + ". 정리할 파일과 같은 디스크의 폴더를 고르세요."
    }

    private func prepareDestination(_ dir: URL) throws {
        if let reason = placeRefusal(dir.path) { throw HouseError(reason) }
        // Validate the existing parent before creating anything below it, even for a nested rule.
        var parent = dir, missing = [URL]()
        while Stamp(parent.path) == nil {
            guard errno == ENOENT, parent.path != "/" else { throw HouseError("옮길 폴더를 확인할 수 없습니다") }
            missing.append(parent)
            parent.deleteLastPathComponent()
        }
        if let reason = tidyRefusal(parent) { throw HouseError(reason) }
        for folder in missing.reversed() {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            guard physical(folder), !isManagedFolder(folder) else { throw HouseError("옮길 폴더를 쓸 수 없습니다") }
        }
    }

    /// Regular files under the roots. Hidden items, links, packages, repositories and partial downloads are left out.
    /// `wanted` drops a file by what `lstat` says before anything is kept for it: a large-file scan lists a handful out of a whole tree.
    func tidyFiles(_ roots: [URL], recursive: Bool, skipping excluded: Set<String> = [], skippingNames: Set<String> = [],
                   stop: TidyStop? = nil, wanted: (stat) -> Bool = { _ in true }) -> [TidyFile] {
        var seen = Set<String>(), out = [TidyFile]()
        let partial: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "aria2", "!qb", "fdmdownload"]
        func visit(_ dir: URL, root: URL, depth: Int) {
            guard stop?.isSet != true,
                  let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isPackageKey], options: [.skipsHiddenFiles]) else { return }
            // Firefox puts an empty file with the final name next to "name.part" until the download ends.
            let arriving = Set(entries.map(\.lastPathComponent).filter { partial.contains(($0 as NSString).pathExtension.lowercased()) }
                .map { ($0 as NSString).deletingPathExtension })
            let folder = dir.path == "/" ? "" : dir.path
            for entry in entries {
                let name = entry.lastPathComponent
                if arriving.contains(name) { continue }
                guard !name.hasPrefix("."), !name.hasPrefix("~$") else { continue }
                let path = folder + "/" + name // Keep the root's spelling; listing may add /private.
                var s = stat()
                guard lstat(path, &s) == 0 else { continue }
                let stamp = Stamp(info: s)
                if stamp.directory {
                    guard recursive, depth < 8, !excluded.contains(path), !skippingNames.contains(name),
                          !isProtected(path), !isManagedFolder(entry) else { continue }
                    visit(dir.appendingPathComponent(name), root: root, depth: depth + 1)
                } else if stamp.regular, wanted(s), !partial.contains((name as NSString).pathExtension.lowercased()), seen.insert(path).inserted {
                    out.append(TidyFile(url: dir.appendingPathComponent(name), stamp: stamp, size: Int64(s.st_size), dataless: s.st_flags & 0x4000_0000 != 0,
                                        allocated: Int64(s.st_blocks) * 512, links: Int(s.st_nlink), root: root))
                }
            }
        }
        for root in roots where tidyRefusal(root) == nil { visit(root.standardizedFileURL, root: root.standardizedFileURL, depth: 0) }
        return out
    }

    // MARK: Duplicates

    /// Byte-identical files. Hard-linked files are left out, and iCloud placeholders are never read.
    static func duplicateSets(_ files: [TidyFile], minimum: Int64, stop: TidyStop? = nil) -> [(digest: String, files: [TidyFile])] {
        let unique = files.filter { !$0.dataless && $0.links == 1 && $0.size >= max(1, minimum) }
        let sameSize = Dictionary(grouping: unique, by: \.size).values.filter { $0.count > 1 }.map { Array($0) }
        return parallelMap(sameSize) { same -> [(String, [TidyFile])] in
            let head = 65_536
            // A stopped read gives no digest, and a file without one is never called a copy.
            guard stop?.isSet != true else { return [] }
            let byHead = Dictionary(grouping: same) { contentDigest($0, limit: head, stop: stop) ?? "?" + $0.id }.filter { $0.value.count > 1 && !$0.key.hasPrefix("?") }
            var found = [(String, [TidyFile])]()
            for (digest, members) in byHead {
                if members[0].size <= Int64(head) { found.append((digest, members)); continue }
                let byFull = Dictionary(grouping: members) { contentDigest($0, stop: stop) ?? "?" + $0.id }
                found += byFull.filter { $0.value.count > 1 && !$0.key.hasPrefix("?") }.map { ($0.key, $0.value) }
            }
            return found
        }.flatMap { $0 }
    }
    /// The order in which copies deserve to stay. The first one is kept.
    func keepOrder(_ files: [TidyFile], _ policy: KeepPolicy) -> [TidyFile] {
        let downloads = home.appendingPathComponent("Downloads").path
        // Worked out once per file: sorting compares each file many times, and the copy mark is three pattern searches.
        struct Ranked { let file: TidyFile; let rank: Int; let copy: Bool; let length: Int }
        let ranked = files.map { Ranked(file: $0, rank: $0.root.path == downloads ? 1 : 0, copy: Self.plainVersions.name($0.name)?.marked ?? false, length: $0.id.count) }
        return ranked.sorted { x, y in
            let a = x.file, b = y.file
            switch policy {
            case .place where x.rank != y.rank: return x.rank < y.rank
            case .oldest where a.modified != b.modified: return a.modified < b.modified
            case .newest where a.modified != b.modified: return a.modified > b.modified
            case .shortest where x.length != y.length: return x.length < y.length
            default: break
            }
            if x.copy != y.copy { return !x.copy } // "보고서.pdf" over "보고서 (1).pdf"
            if policy != .newest && a.modified != b.modified { return a.modified < b.modified }
            return x.length != y.length ? x.length < y.length : a.id < b.id
        }.map(\.file)
    }
    private static let plainVersions = VersionMatcher(words: [])

    // MARK: Large files

    /// Files that take up at least `minimum` on this disk. iCloud placeholders and hard links would free nothing.
    static func largeFiles(_ files: [TidyFile], minimum: Int64) -> [TidyFile] {
        files.filter { !$0.dataless && $0.links == 1 && $0.allocated >= max(1, minimum) }
            .map { file in
                var file = file
                file.size = file.allocated
                return file
            }.sorted { $0.size != $1.size ? $0.size > $1.size : $0.id < $1.id }
    }
    /// The last time a person opened the file. The file system's access date also moves when Spotlight or a backup reads it.
    static func lastOpened(_ url: URL) -> Date? {
        MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
    }

    // MARK: Versions

    static func versionFamilies(_ files: [TidyFile], _ matcher: VersionMatcher) -> [(key: String, files: [TidyFile])] {
        var families = [String: [TidyFile]]()
        for f in files { if let v = matcher.name(f.name) { families[f.folder.path + "\n" + v.key, default: []].append(f) } }
        return families.filter { $0.value.count > 1 && $0.value.contains { matcher.name($0.name)!.marked } }
            .map { (String($0.key.split(separator: "\n").last!), $0.value.sorted { $0.modified > $1.modified }) }
    }
    func backupFolder(for file: TidyFile, _ s: TidySettings) -> URL? {
        switch s.versionAction {
        case .trash: return nil
        case .backupHere: return s.backupNameValid ? file.folder.appendingPathComponent(s.backupName) : nil
        case .backupCentral:
            guard let central = s.central.map(URL.init(fileURLWithPath:)), tidyRefusal(central) == nil else { return nil }
            let relative = file.folder.path == file.root.path ? "" : String(file.folder.path.dropFirst(file.root.path.count + 1))
            let home = central.standardizedFileURL
            // A backup place that holds the file would rename it in place or back up its own backups on the next scan.
            guard !file.url.standardizedFileURL.path.hasPrefix(home.path + "/") else { return nil }
            let base = home.appendingPathComponent(file.root.lastPathComponent)
            return relative.isEmpty ? base : base.appendingPathComponent(relative)
        }
    }

    // MARK: Sorting

    /// The first rule that places a file, and the folder it goes into. Nil leaves the file where it is.
    struct SortPlace { let rule: String; let id: UUID?; let folder: URL }
    /// `diskSpelling` that remembers its answers, for one pass.
    static func spellingMemo() -> (URL) -> URL {
        var known = [String: URL]()
        return { url in
            if let hit = known[url.path] { return hit }
            let spelled = diskSpelling(url)
            known[url.path] = spelled
            return spelled
        }
    }
    /// `spelling` lets a pass over many files look each folder up on the disk once. A move always asks the disk itself.
    static func sortDestination(_ f: TidyFile, _ s: TidySettings, context: FileContext? = nil, spelling: (URL) -> URL = diskSpelling) -> SortPlace? {
        let ctx = context ?? FileContext(f)
        for rule in s.rules where rule.matches(ctx) {
            guard let parts = rule.path(ctx) else { continue }
            var folder = rule.destination.map { URL(fileURLWithPath: $0) } ?? f.folder
            for part in parts { folder.appendPathComponent(part) }
            folder = spelling(folder)
            return folder.path == f.folder.path ? nil : SortPlace(rule: rule.name, id: rule.id, folder: folder) // Already in place: it stays.
        }
        guard s.others else { return nil }
        let folder = spelling(f.folder.appendingPathComponent("기타"))
        return folder.path == f.folder.path ? nil : SortPlace(rule: "규칙에 없는 파일", id: nil, folder: folder)
    }

    // MARK: Scanning

    /// `off` holds folders the user switched off. One inside a folder that is on is not walked into.
    func tidyGroups(_ tab: TidyTab, roots: [URL], settings s: TidySettings, off: Set<String> = [], stop: TidyStop? = nil) -> [TidyGroup] {
        var skip = off, names = Set<String>()
        if s.backupNameValid { names.insert(s.backupName) }
        if let central = s.central { skip.insert(URL(fileURLWithPath: central).standardizedFileURL.path) }
        let single = { (i: stat) in i.st_nlink == 1 && i.st_flags & 0x4000_0000 == 0 }
        switch tab {
        case .large:
            let least = max(1, s.largeMinimum)
            let files = tidyFiles(roots, recursive: true, skipping: off, stop: stop) { single($0) && Int64($0.st_blocks) * 512 >= least }
            return Self.largeFiles(files, minimum: s.largeMinimum).map { file in
                var file = file
                file.used = Self.lastOpened(file.url)
                return TidyGroup(id: file.id, title: file.name, files: [file])
            }
        case .duplicates:
            let least = max(1, s.minimum)
            let files = tidyFiles(roots, recursive: true, skipping: skip, skippingNames: names, stop: stop) { single($0) && Int64($0.st_size) >= least }
            let sets = Self.duplicateSets(files, minimum: s.minimum, stop: stop)
            return sets.map { set in
                let ordered = keepOrder(set.files, s.keep)
                return TidyGroup(id: set.digest, title: ordered[0].name, files: ordered, keep: [ordered[0].id], digest: set.digest)
            }.sorted { a, b in
                let x = a.files[0].size * Int64(a.files.count - 1), y = b.files[0].size * Int64(b.files.count - 1)
                return x != y ? x > y : a.title < b.title
            }
        case .versions:
            let families = Self.versionFamilies(tidyFiles(roots, recursive: true, skipping: skip, skippingNames: names, stop: stop), s.versions)
            return families.map { family in
                TidyGroup(id: family.files[0].folder.path + "\n" + family.key, title: family.files[0].name, files: family.files,
                          keep: Set(family.files.prefix(s.versionKeep).map(\.id)), key: family.key)
            }.sorted { $0.removable.reduce(0) { $0 + $1.size } > $1.removable.reduce(0) { $0 + $1.size } }
        case .sort:
            var groups = [String: TidyGroup]()
            let spelling = Self.spellingMemo()
            for f in tidyFiles(roots, recursive: false, stop: stop) {
                guard let place = Self.sortDestination(f, s, spelling: spelling) else { continue }
                groups[place.folder.path, default: TidyGroup(id: place.folder.path, title: place.rule, files: [], destination: place.folder)].files.append(f)
            }
            return groups.values.map { g in
                var g = g
                g.files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return g
            }.sorted { a, b in a.title != b.title ? a.title.localizedStandardCompare(b.title) == .orderedAscending : a.id < b.id }
        }
    }

    // MARK: Applying

    /// Rechecks every item against the disk and the current settings, then moves it. Nothing is overwritten or deleted.
    func applyTidy(_ items: [TidyItem], settings s: TidySettings, roots: [URL], off: Set<String> = [],
                   trash: (URL) throws -> Void = { try fm.trashItem(at: $0, resultingItemURL: nil) },
                   rename: (URL, URL) throws -> Void = renameExclusive) -> TidyReport {
        var report = TidyReport()
        let selected = Set(items.map(\.file.stamp))
        let open = Self.openFiles(items.map(\.id))
        var verifiedKeepers = [String: Bool]()
        let allowed = roots.filter { tidyRefusal($0) == nil }.map { $0.standardizedFileURL.path }
        let matcher = s.versions
        let sortRoots = Set(s.sortTargets.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        for item in items {
            let f = item.file
            func fail(_ reason: String) { report.failed.append(shortPath(f.url) + "  ·  " + reason) }
            guard let scope = allowed.filter({ f.id.hasPrefix($0 + "/") }).map(\.count).max(), tidyRefusal(f.folder) == nil, physical(f.url),
                  let now = Stamp(f.id), now == f.stamp, now.regular else {
                fail("검사 후 바뀌었거나 정리할 폴더에서 빠졌습니다. 다시 검사하세요"); continue
            }
            // The nearest folder above the file decides: one switched off inside a folder that is on keeps its files.
            if case .sort = item.check {} else if off.contains(where: { $0.count > scope && f.id.hasPrefix($0 + "/") }) {
                fail("꺼 둔 폴더 안의 파일입니다"); continue
            }
            if f.recent { fail("방금 바뀐 파일"); continue }
            if open.contains(f.id) { fail("앱이 열어 둔 파일"); continue }
            var destination: URL?
            switch item.check {
            case .large(let minimum):
                var info = stat()
                guard lstat(f.id, &info) == 0, Stamp(info: info) == f.stamp, info.st_nlink == 1, info.st_flags & 0x4000_0000 == 0,
                      Int64(info.st_blocks) * 512 >= minimum else {
                    fail("검사 후 크기가 바뀌었습니다. 다시 검사하세요"); continue
                }
            case .duplicate(let keeper, let digest):
                guard !selected.contains(keeper.stamp) else { fail("남길 파일도 함께 골랐습니다"); continue }
                let key = keeper.id + "\n" + digest
                let kept = verifiedKeepers[key] ?? (Stamp(keeper.id) == keeper.stamp && physical(keeper.url) && contentDigest(keeper) == digest)
                verifiedKeepers[key] = kept
                guard kept else { fail("남길 파일이 바뀌었거나 사라져서 이 사본도 남겼습니다"); continue }
                guard keeper.id != f.id, contentDigest(f) == digest else { fail("내용이 남길 파일과 다릅니다"); continue }
                // Only the digest is cached. The keeper can disappear while another copy is being read.
                guard Stamp(keeper.id) == keeper.stamp, physical(keeper.url) else {
                    fail("남길 파일이 바뀌었거나 사라져서 이 사본도 남겼습니다"); continue
                }
            case .version(let keeper, let key):
                guard !selected.contains(keeper.stamp), keeper.id != f.id, Stamp(keeper.id) == keeper.stamp, keeper.folder.path == f.folder.path,
                      matcher.name(f.name)?.key == key, matcher.name(keeper.name)?.key == key else {
                    fail("남길 버전이 바뀌었거나 사라져서 남겼습니다"); continue
                }
                destination = backupFolder(for: f, s)
                guard s.versionAction == .trash || destination != nil else {
                    fail("백업 위치를 확인할 수 없습니다"); continue
                }
            case .sort(let folder):
                guard sortRoots.contains(f.folder.path), let now = Self.sortDestination(f, s), now.folder.path == folder.standardizedFileURL.path else {
                    fail("분류 규칙이 바뀌었습니다. 다시 검사하세요"); continue
                }
                destination = now.folder
            }
            switch item.action {
            case .trash:
                guard destination == nil, physical(f.url), Stamp(f.id) == now else { fail("정리 방법이나 파일이 바뀌었습니다. 다시 검토하세요"); continue }
                do { try trash(f.url); report.trashed.append(f.id) } catch { fail(error.localizedDescription) }
            case .move(let folder):
                guard let destination, destination.standardizedFileURL.path == folder.standardizedFileURL.path else {
                    fail("옮길 위치가 바뀌었습니다. 다시 검토하세요"); continue
                }
                do {
                    let dir = destination.standardizedFileURL
                    guard Self.canMoveSafely(in: f.folder) else { throw HouseError(Self.unsafeVolume) }
                    try prepareDestination(dir)
                    guard let d = Stamp(dir.path), d.directory else { throw HouseError("옮길 폴더를 쓸 수 없습니다") }
                    guard d.device == f.stamp.device else { throw HouseError(Self.otherVolume) }
                    let target = Self.freeName(in: dir, for: f.name)
                    guard physical(f.url), Stamp(f.id) == now else { throw HouseError("검사 후 파일이 바뀌었습니다") }
                    try rename(f.url, target)
                    report.moved.append(TidyMove(from: f.id, to: target.path, device: now.device, inode: now.inode, seconds: now.seconds, nanos: now.nanos))
                } catch { fail(error.localizedDescription) }
            }
        }
        return report
    }
    /// One automatic sorting run: every file the rules place, untouched for an hour, is moved. Nothing goes to the Trash.
    /// A copied or unpacked file keeps its old date, so the time it arrived in the folder counts as well.
    func autoSort(_ s: TidySettings, arrived: (TidyFile) -> Date? = { FileContext($0).added },
                  rename: (URL, URL) throws -> Void = renameExclusive) -> TidyReport {
        let roots = s.sortTargets.map { URL(fileURLWithPath: $0) }.filter { tidyRefusal($0) == nil }
        guard !roots.isEmpty else { return TidyReport(failed: ["자동 분류할 폴더를 찾을 수 없습니다"]) }
        let settled = Date().addingTimeInterval(-3600)
        let items = tidyGroups(.sort, roots: roots, settings: s).flatMap { g in
            // A file whose arrival time cannot be read may have arrived just now.
            g.files.filter { f in f.modified < settled && arrived(f).map { $0 < settled } == true }
                .map { TidyItem(file: $0, check: .sort(destination: g.destination!), action: .move(g.destination!)) }
        }
        return applyTidy(items, settings: s, roots: roots, trash: { _ in throw HouseError("자동 분류는 휴지통을 쓰지 않습니다") }, rename: rename)
    }
    /// "사진.jpg", then "사진 2.jpg", "사진 3.jpg": an existing name is never replaced.
    static func freeName(in dir: URL, for name: String) -> URL {
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var candidate = dir.appendingPathComponent(name)
        var n = 2
        while Stamp(candidate.path) != nil {
            candidate = dir.appendingPathComponent(stem + " \(n)" + (ext.isEmpty ? "" : "." + ext))
            n += 1
        }
        return candidate
    }
}
