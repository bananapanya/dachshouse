import AppKit
import Darwin
import Foundation

let fm = FileManager.default
let userHome = fm.homeDirectoryForCurrentUser.standardizedFileURL
let applicationID = "com.bananapanya.dachshouse"
func shortPath(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
func diskText(_ n: Int64) -> String {
    (0..<1000).contains(n) ? "\(n) B" : ByteCountFormatter.string(fromByteCount: n, countStyle: .decimal)
}
func changeText(_ n: Int64) -> String { n == 0 ? "변화 없음" : (n > 0 ? "+" : "−") + diskText(abs(n)) }

struct Stamp: Hashable {
    var device: Int32
    var inode: UInt64
    var seconds: Int
    var nanos: Int
    var kind: UInt16
    init?(_ path: String) {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        self.init(info: s)
    }
    init(info s: stat) {
        device = s.st_dev
        inode = s.st_ino
        seconds = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
        kind = s.st_mode & S_IFMT
    }
    var directory: Bool { kind == S_IFDIR }
    var regular: Bool { kind == S_IFREG }
}
struct Usage: Codable, Equatable {
    let bytes: Int64
    let partial: Bool
    var newest: Int64? // Optional so saved measurements from older versions still decode.
    init(_ url: URL) {
        let r = ds_measure(url.path)
        bytes = r.bytes
        partial = r.incomplete != 0
        newest = r.newest
    }
    var text: String { Self.text(bytes, partial: partial) }
    /// Nothing measured in a folder that could not be read is not zero.
    static func text(_ bytes: Int64, partial: Bool) -> String { bytes == 0 && partial ? "확인 불가" : diskText(bytes) + (partial ? "+" : "") }

    static func totalText(_ values: [Usage?]) -> String {
        let known = values.compactMap { $0 }
        guard values.isEmpty || !known.isEmpty else { return "—" }
        let partial = known.count != values.count || known.contains(where: \.partial)
        return text(known.reduce(0) { $0 + $1.bytes }, partial: partial)
    }
}
func physical(_ url: URL) -> Bool {
    let u = url.standardizedFileURL
    return u.resolvingSymlinksInPath().path == u.path
}
/// The same path spelled as it is stored, so a rule that says "pdf" finds an existing "PDF". Links are not followed.
func diskSpelling(_ url: URL) -> URL {
    func storedName(_ path: String) -> String? {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_NAME)
        var buffer = [UInt8](repeating: 0, count: 1100)
        guard getattrlist(path, &list, &buffer, buffer.count, UInt32(FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw in
            let start = 4 + Int(raw.loadUnaligned(fromByteOffset: 4, as: Int32.self))
            guard start >= 12, start < raw.count else { return nil }
            return String(decoding: raw[start...].prefix { $0 != 0 }, as: UTF8.self)
        }
    }
    var path = ""
    var missing = false
    for part in url.standardizedFileURL.pathComponents.dropFirst() {
        // A mount point reports its volume's name, which may be unrelated to the folder it is mounted on.
        if !missing, let stored = storedName(path + "/" + part) {
            path += "/" + (stored.lowercased() == part.lowercased() ? stored : part)
        } else {
            missing = true
            path += "/" + part
        }
    }
    return path.isEmpty ? url : URL(fileURLWithPath: path, isDirectory: true)
}
func safeComponent(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.utf8.contains(0)
}

struct MacApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundle: String
    let version: String
    let modified: Date?
    let protected: Bool
    let source: InstallSource
    var placement = Placement.installed
    var groups: [String] = []    // App Group containers named in the signature
    var embedded: [String] = []  // Bundle IDs of extensions and helpers inside the app
    var team: String?            // The developer team that signed it; group containers carry it as a prefix
    var nested: [String] = []    // Every bundle ID found inside, whatever it is named. These protect files; only `embedded` claims them.
    var updates: String?         // Folder electron-updater downloads into, as the app's own manifest names it
    var workspace: String?       // "JetBrains/IntelliJIdea2025.3": the folder an IDE's manifest names for its settings, caches and logs
    // The path and the lowercase ID, kept: the list compares every app by them on each redraw.
    let id: String
    let bundleKey: String
    init(url: URL, name: String, bundle: String, version: String, modified: Date?, protected: Bool, source: InstallSource,
         placement: Placement = .installed, groups: [String] = [], embedded: [String] = [], team: String? = nil, nested: [String] = [],
         updates: String? = nil, workspace: String? = nil) {
        self.url = url; self.name = name; self.bundle = bundle; self.version = version; self.modified = modified
        self.protected = protected; self.source = source; self.placement = placement; self.groups = groups; self.embedded = embedded
        self.team = team; self.nested = nested; self.updates = updates; self.workspace = workspace
        id = url.path
        bundleKey = bundle.lowercased()
    }
    var fileName: String { url.deletingPathExtension().lastPathComponent }
    /// Homebrew and pkg installs need their own removal; moving the bundle alone would leave services behind.
    var bodyMovable: Bool { !protected && source.cask == nil && !source.manual }
}
struct Layout {
    static var runningBundleIDs: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }
    static let appProfiles = ["com.anthropic.claudefordesktop": "Claude", "com.openai.codex": "Codex",
                              "com.microsoft.VSCode": "Code", "com.google.Chrome": "Google/Chrome"]
    var home = userHome
    var appRoots: [URL]
    var brewPrefixes: [URL]
    var temp: URL
    /// The per-user cache folder beside the temporary one (`DARWIN_USER_CACHE_DIR`). Apps keep shader and code caches there by bundle ID.
    var userCache: URL
    var claude: URL
    var codex: URL
    var projectRoots: [URL] = []
    var strayFinder: () -> [URL] = { [] }
    var registeredCopies: (String) -> [URL] = { _ in [] }
    /// Ends a job launchd still runs from an agent file that was moved. Nil when nothing was loaded from it, false when it would not end.
    var endAgent: (_ label: String, _ file: URL) -> Bool? = { _, _ in nil }
    init(home: URL = userHome, roots: [URL]? = nil, temp: URL? = nil) {
        self.home = home
        brewPrefixes = home.path == userHome.path ? CaskCatalog.standard : []
        appRoots = roots ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                             home.appendingPathComponent("App"), URL(fileURLWithPath: "/System/Applications"),
                             // Keychain Access, Archive Utility and the other utilities macOS keeps out of the Applications folder.
                             URL(fileURLWithPath: "/System/Library/CoreServices/Applications")]
        self.temp = temp ?? fm.temporaryDirectory.resolvingSymlinksInPath()
        // TMPDIR can be pointed anywhere, so the real folder is asked for by name. Checks get the one beside their own.
        userCache = temp.map { $0.deletingLastPathComponent().appendingPathComponent("C") } ?? Self.systemFolder(_CS_DARWIN_USER_CACHE_DIR)
            ?? self.temp.deletingLastPathComponent().appendingPathComponent("C")
        func agentRoot(_ key: String, _ fallback: String) -> URL {
            if home == userHome, let value = ProcessInfo.processInfo.environment[key], value.hasPrefix("/") {
                return URL(fileURLWithPath: value).standardizedFileURL
            }
            return home.appendingPathComponent(fallback)
        }
        claude = agentRoot("CLAUDE_CONFIG_DIR", ".claude")
        codex = agentRoot("CODEX_HOME", ".codex")
        if home.path == userHome.path {
            var seen = Set<String>()
            projectRoots = ["Work", "Projects", "Developer", "dev", "Code", "src", "repos", "Documents/GitHub"]
                .map { diskSpelling(home.appendingPathComponent($0, isDirectory: true)) }.filter { seen.insert($0.path).inserted }
            strayFinder = { spotlightApps(home: home) }
            registeredCopies = { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) }
            endAgent = LaunchJobs.end
        }
    }
    private static func systemFolder(_ name: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(name, &buffer, buffer.count) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true).resolvingSymlinksInPath()
    }
    func inventory() -> [MacApp] {
        var seen = Set<String>(), found = [(url: URL, stray: Bool)]()
        let catalog = CaskCatalog(prefixes: brewPrefixes)
        for base in appRoots {
            guard let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey],
                                        options: [], errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                let facts = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey])
                // Asked at a file or a link, the enumerator skips the folder it reads next.
                let folder = facts?.isDirectory == true
                if u.lastPathComponent.hasPrefix(".") {
                    if folder { e.skipDescendants() }
                } else if u.pathExtension.lowercased() == "app" {
                    // The hidden flag does not stop here: macOS sets it on the link it keeps for Safari in /Applications.
                    if folder { e.skipDescendants() }
                    if seen.insert(u.standardizedFileURL.path).inserted { found.append((u, false)) }
                } else if folder && (e.level >= 6 || facts?.isPackage == true || facts?.isHidden == true) {
                    e.skipDescendants()
                }
            }
        }
        for u in strayFinder() where seen.insert(u.standardizedFileURL.path).inserted { found.append((u, true)) }
        // Each app waits for pkgutil and a signature check.
        return parallelMap(found) { describe($0.url, catalog: catalog, stray: $0.stray) }.compactMap { $0 }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func describe(_ u: URL, catalog: CaskCatalog, stray: Bool) -> MacApp? {
        guard let b = Bundle(url: u) else { return nil }
        // Bundle keeps the first Info.plist it read for a path, so an app updated since then would show its old version.
        let info = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? b.infoDictionary ?? [:]
        guard let ident = info["CFBundleIdentifier"] as? String, safeComponent(ident) else { return nil }
        let name = (b.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleDisplayName"] as? String) ?? u.deletingPathExtension().lastPathComponent
        let source = identifySource(u, catalog: catalog)
        let itself = u.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let immutable = source.channel == .system || u.path.hasPrefix("/System/") || u.path.hasPrefix("/Volumes/") || !physical(u) || itself
        let system = source.channel == .system
        // System apps are read too: Shortcuts keeps its data in groups that do not carry Apple's name.
        let signed = signingFacts(for: u)
        let nested = system ? [] : nestedIDs(in: u)
        return MacApp(url: u, name: name, bundle: ident,
                      version: info["CFBundleShortVersionString"] as? String ?? "—",
                      modified: (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      protected: immutable, source: source,
                      placement: system ? .system : Placement.of(u, bundle: ident, stray: stray, home: home),
                      groups: signed.groups,
                      embedded: system ? [] : embeddedIDs(in: u, owner: ident, nested: nested), team: signed.team,
                      nested: nested,
                      updates: system ? nil : updateFolder(of: u), workspace: system ? nil : workspaceFolder(of: u))
    }
}
enum Kind: String, CaseIterable {
    case app = "앱 본체", cache = "캐시", temp = "임시 파일", log = "로그", history = "기록", data = "사용자 데이터", prefs = "설정", build = "빌드 결과", deps = "의존성", leftover = "잔여 후보"
    var symbol: String {
        switch self {
        case .app: return "app"
        case .cache: return "square.3.layers.3d"
        case .temp: return "clock"
        case .log: return "list.bullet.rectangle"
        case .history: return "text.bubble"
        case .data: return "folder"
        case .prefs: return "slider.horizontal.3"
        case .build: return "hammer"
        case .deps: return "cube.box"
        case .leftover: return "shippingbox"
        }
    }
    var disposable: Bool { self == .cache || self == .log || self == .temp }
}
enum Origin: Hashable { case app(String), ai, dev, leftover }
struct Candidate: Identifiable {
    let url: URL
    var title: String
    var owner: String
    var kind: Kind
    var stamp: Stamp
    var size: Usage
    var origin: Origin
    var ownerID: String?
    var group: String
    var caution: String?
    var reason: String?
    let id: String // The path, kept: lists look every row up by it on each redraw.
    init(url: URL, title: String, owner: String, kind: Kind, stamp: Stamp, size: Usage, origin: Origin,
         ownerID: String? = nil, group: String, caution: String? = nil, reason: String? = nil) {
        self.url = url; self.title = title; self.owner = owner; self.kind = kind; self.stamp = stamp
        self.size = size; self.origin = origin; self.ownerID = ownerID; self.group = group; self.caution = caution
        self.reason = reason
        id = url.path
    }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(max(Int64(stamp.seconds), size.newest ?? 0))) }
    /// Why a leftover has to be picked by hand. Its owner is a guess, and a file written today has one somewhere.
    var doubt: String? {
        caution ?? (origin == .leftover && date > Date().addingTimeInterval(-86400) ? "24시간 안에 바뀜" : nil)
    }
    // CLI agents reopen a transcript for each write and builds come and go, so "not open right now" is not "unused".
    var recentUse: String? {
        if origin == .dev && kind != .cache && size.partial { return "폴더 일부를 확인할 수 없음" }
        guard date > Date().addingTimeInterval(-86400) else { return nil }
        if kind == .history { return "24시간 안에 사용한 기록" }
        if origin == .dev && kind != .cache { return "24시간 안에 변경된 폴더" }
        return nil
    }
}
struct Rule {
    var url: URL
    var title: String
    var owner: String
    var kind: Kind
    var origin: Origin
    var ownerID: String?
    var group: String?   // The software or project a person would name; owner when absent
    var caution: String? // Why this one deserves a second look
    var reason: String?  // What a leftover was judged by: what was looked for and not found
    var measured: Usage? // Set when making the rule already had to measure the folder
    var tree = false     // A history rule that names a folder. The others name one transcript file.
    var partID: String?  // The helper or extension inside the owner that these files belong to. It can run while its app is closed.
    func currentStamp() -> Stamp? {
        guard let stamp = Stamp(url.path), stamp.regular || stamp.directory,
              kind != .history || (tree ? stamp.directory : stamp.regular), origin != .dev || stamp.directory,
              physical(url) else { return nil }
        return stamp
    }
    /// `stamp` is the one `currentStamp` gave. A single file holds no app, and thousands of transcripts are moved at once.
    func inUse(_ stamp: Stamp) -> String? {
        let running = Layout.runningBundleIDs
        if let ownerID, running.contains(ownerID.lowercased()) { return "앱을 종료한 뒤 다시 시도하세요" }
        if let partID, running.contains(partID.lowercased()) { return "실행 중인 도우미를 종료한 뒤 다시 시도하세요 · " + partID }
        if stamp.directory, runsInside(url.path) { return "이 위치에서 실행 중인 앱을 종료하세요" }
        return nil
    }
    func item() -> Candidate? {
        guard let stamp = currentStamp() else { return nil }
        return Candidate(url: url, title: title, owner: owner, kind: kind, stamp: stamp,
                         size: measured ?? Usage(url), origin: origin, ownerID: ownerID, group: group ?? owner, caution: caution, reason: reason)
    }
}
extension Array where Element == Candidate {
    var sizeText: String { Usage.totalText(map(\.size)) }
}

struct CandidateGroup: Identifiable {
    let id: String
    let items: [Candidate]
    var bytes: Int64 { items.reduce(0) { $0 + $1.size.bytes } }
    var partial: Bool { items.contains { $0.size.partial } }
    var newest: Date { items.map(\.date).max() ?? .distantPast }
    var caution: String? { items.lazy.compactMap(\.caution).first }
    var doubts: Int { items.filter { $0.doubt != nil }.count }
    /// "캐시 3 · 앱 데이터 1", most frequent first
    func summary(by label: (Candidate) -> String) -> String {
        let counts: [(name: String, count: Int)] = Dictionary(grouping: items, by: label).map { ($0.key, $0.value.count) }
        let ordered = counts.sorted { a, b in a.count != b.count ? a.count > b.count : a.name < b.name }
        return ordered.map { $0.name + " " + String($0.count) }.joined(separator: " · ")
    }
    static func make(_ items: [Candidate]) -> [CandidateGroup] {
        let groups: [CandidateGroup] = Dictionary(grouping: items, by: \.group).map { name, members in
            CandidateGroup(id: name, items: members.sorted { $0.size.bytes > $1.size.bytes })
        }
        return groups.sorted { a, b in a.bytes != b.bytes ? a.bytes > b.bytes : a.id < b.id }
    }
}
extension Layout {
    /// Copies macOS knows about in folders the inventory does not cover.
    func unlistedCopies(of app: MacApp, known: [MacApp]) -> [URL] {
        let paths = Set((known + [app]).map { $0.url.resolvingSymlinksInPath().path })
        return registeredCopies(app.bundle).filter { url in
            !paths.contains(url.resolvingSymlinksInPath().path) && !missing(url.path) && !inTrash(url.path)
        }
    }
    /// Unlisted copies that keep the app's data. A loose one, such as a mounted installer image, does not, as with listed copies.
    func outsideOwners(of app: MacApp, apps: [MacApp]) -> [URL] {
        unlistedCopies(of: app, known: apps.filter { $0.bundleKey == app.bundleKey })
            .filter { app.placement.stray || !isStrayLocation($0.path, home: home) }
    }
    /// Bundles only, for removing several copies at once. Their data stays: it may belong to another copy.
    func bodies(of chosen: [MacApp], apps: [MacApp]) -> [Candidate] {
        chosen.compactMap { app in appRules(app, apps: apps).first { $0.kind == .app }?.item() }
    }
    func appRules(_ app: MacApp, apps: [MacApp]) -> [Rule] {
        guard !app.protected else { return [] }
        func rule(_ url: URL, _ title: String, _ kind: Kind) -> Rule {
            Rule(url: url, title: title, owner: app.name, kind: kind, origin: .app(app.id),
                 ownerID: kind == .app && app.placement.stray ? nil : app.bundle)
        }
        var list = app.bodyMovable ? [rule(app.url, app.name, .app)] : []
        // Data is shared by every copy of a bundle ID. A test build never owns it; an installed app does unless installed twice.
        let same = apps.filter { $0.bundleKey == app.bundleKey }
        let rivals = app.placement.stray ? same : same.filter { !$0.placement.stray }
        guard rivals.count <= 1 else { return list }
        if !outsideOwners(of: app, apps: apps).isEmpty { return list }
        let lib = home.appendingPathComponent("Library")
        let id = app.bundle
        let specs: [(String, Kind)] = [("Caches/" + id, .cache), ("Logs/" + id, .log),
            ("Preferences/" + id + ".plist", .prefs), ("Application Support/" + id, .data),
            ("HTTPStorages/" + id, .data), ("HTTPStorages/" + id + ".binarycookies", .data),
            ("WebKit/" + id, .data), ("Saved Application State/" + id + ".savedState", .data),
            ("Containers/" + id, .data), ("Application Scripts/" + id, .data),
            ("Caches/" + id + ".ShipIt", .cache), ("Cookies/" + id + ".binarycookies", .data),
            ("Caches/com.apple.nsurlsessiond/Downloads/" + id, .cache)]
        for (folder, kind) in Self.crashFolders { list.append(rule(lib.appendingPathComponent(folder + "/" + id), "오류 기록", kind)) }
        for (rel, kind) in specs {
            let u = lib.appendingPathComponent(rel)
            list.append(rule(u, rel.components(separatedBy: "/")[0], kind))
        }
        // Conventional display names can also be shared vendor folders. Only map verified product profiles.
        if let profile = Self.appProfiles[id] {
            list.append(rule(lib.appendingPathComponent("Application Support/" + profile), profile + " 로컬 프로필", .data))
        }
        list.append(rule(temp.appendingPathComponent(id), "앱 임시 파일", .temp))
        list.append(rule(userCache.appendingPathComponent(id), "앱 임시 캐시", .cache))
        // Names here are the ID with something after it, so they are looked up instead of spelled out.
        let key = app.bundleKey
        let webCaches = names(in: userCache).filter { $0.contains("+") }
        for name in webCaches where Self.cacheClient(name)?.lowercased() == key {
            list.append(rule(userCache.appendingPathComponent(name), "웹 보기 캐시", .cache))
        }
        let hostFiles = names(in: lib.appendingPathComponent("Preferences/ByHost"))
        for name in hostFiles where [key, key + ".shipit"].contains(Self.hostDomain(name)?.lowercased()) {
            list.append(rule(lib.appendingPathComponent("Preferences/ByHost/" + name), "이 Mac 전용 설정", .prefs))
        }
        let recents = "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        for name in names(in: lib.appendingPathComponent(recents)) where Self.recentsOwner(name)?.lowercased() == key {
            list.append(rule(lib.appendingPathComponent(recents + "/" + name), "최근 문서 목록", .data))
        }
        for part in app.embedded {
            let key = part.lowercased()
            // Another copy of this app holds the same parts, and was already told apart above. Any other app that holds one keeps it.
            guard !apps.contains(where: { $0.bundleKey != app.bundleKey && ($0.bundleKey == key || ($0.embedded + $0.nested).contains { $0.lowercased() == key }) }) else { continue }
            func piece(_ url: URL, _ kind: Kind) {
                var found = rule(url, "확장 · " + part, kind)
                found.partID = part
                list.append(found)
            }
            for (rel, kind) in [("Containers/" + part, Kind.data), ("Application Scripts/" + part, .data),
                                ("Caches/" + part, .cache), ("Preferences/" + part + ".plist", .prefs), ("HTTPStorages/" + part, .data),
                                ("HTTPStorages/" + part + ".binarycookies", .data), ("WebKit/" + part, .data)] {
                piece(lib.appendingPathComponent(rel), kind)
            }
            piece(userCache.appendingPathComponent(part), .cache)
            for name in webCaches where Self.cacheClient(name)?.lowercased() == key {
                piece(userCache.appendingPathComponent(name), .cache)
            }
            for name in hostFiles where Self.hostDomain(name)?.lowercased() == key {
                piece(lib.appendingPathComponent("Preferences/ByHost/" + name), .prefs)
            }
        }
        // Folders whose names say nothing of the app's ID. The app's own manifest names them, so no guess is made.
        // A manifest is only the app's own word, though: it cannot name a folder another app is known by.
        func foreign(_ folder: String) -> Bool {
            let spelled = folder.lowercased(), parts = spelled.components(separatedBy: "/")
            return apps.contains { other in
                other.bundleKey != key && parts.contains { [other.name.lowercased(), other.fileName.lowercased(), other.bundleKey].contains($0) }
            } || Self.appProfiles.contains { id, profile in
                let profile = profile.lowercased()
                return id.lowercased() != key && (profile == spelled || profile.hasPrefix(spelled + "/") || spelled.hasPrefix(profile + "/"))
            }
        }
        if let folder = app.updates, !foreign(folder), !apps.contains(where: { $0.bundleKey != app.bundleKey && $0.updates?.lowercased() == folder.lowercased() }) {
            for root in Self.updateDownloads { list.append(rule(lib.appendingPathComponent(root + "/" + folder), "내려받은 업데이트", .cache)) }
        }
        if let folder = app.workspace, !foreign(folder), !apps.contains(where: { $0.bundleKey != app.bundleKey && $0.workspace?.lowercased() == folder.lowercased() }) {
            list.append(rule(lib.appendingPathComponent("Application Support/" + folder), "IDE 설정과 플러그인", .data))
            // Local History is kept among the caches. It is the only copy of edits that were never committed.
            list.append(rule(lib.appendingPathComponent("Caches/" + folder), "IDE 캐시와 로컬 기록", .data))
            list.append(rule(lib.appendingPathComponent("Logs/" + folder), "IDE 로그", .log))
        }
        for group in app.groups where !apps.contains(where: { $0.bundleKey != app.bundleKey && $0.groups.contains(group) }) {
            list.append(rule(lib.appendingPathComponent("Group Containers/" + group), "공유 데이터 · " + group, .data))
            list.append(rule(lib.appendingPathComponent("Application Scripts/" + group), "공유 스크립트 · " + group, .data))
        }
        // An agent belongs to the app it starts, or to the app its label is named after when no other app is closer to that name.
        func named(_ label: String, after id: String) -> Bool { label == id || label.hasPrefix(id + ".") }
        for agent in launchAgents() {
            let label = agent.label.lowercased()
            let closer = apps.contains { $0.bundleKey != key && $0.bundleKey.count > key.count && named(label, after: $0.bundleKey) }
            if agent.program.hasPrefix(app.url.path + "/") || (named(label, after: key) && !closer) {
                list.append(rule(agent.url, "로그인 시 자동 실행", .prefs))
            }
        }
        // A folder named after the app counts only when no other app uses that name and it is not a vendor folder.
        let vendors: Set<String> = ["google", "microsoft", "adobe", "jetbrains", "apple", "mozilla", "electron", "chromium", "openai"]
        if app.placement != .web {
            for name in Set([app.name, app.fileName]) where safeComponent(name) && !vendors.contains(name.lowercased()) {
                let spelled = name.lowercased()
                guard !apps.contains(where: { $0.bundleKey != app.bundleKey &&
                    [$0.name.lowercased(), $0.fileName.lowercased(), $0.bundleKey, Self.appProfiles[$0.bundle]?.lowercased()].contains(spelled)
                }) else { continue }
                // Crash reporters file their reports under the name of the app, not its ID.
                for (sub, kind) in [("Application Support", Kind.data), ("Caches", .cache), ("Logs", .log),
                                    ("Caches/SentryCrash", .cache), ("Caches/KSCrash", .cache)] {
                    list.append(rule(lib.appendingPathComponent(sub + "/" + name), sub + " · 앱과 같은 이름", kind))
                }
            }
        }
        var seen = Set<String>()
        return list.filter { seen.insert($0.url.path).inserted }
    }

    func names(in folder: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] }
    func inTrash(_ path: String) -> Bool { path.hasPrefix(home.path + "/.Trash/") || path.contains("/.Trashes/") }
    /// "com.example.App.9225F535-….plist" in Preferences/ByHost → "com.example.App". The UUID names this Mac.
    static func hostDomain(_ file: String) -> String? {
        guard file.hasSuffix(".plist") else { return nil }
        let stem = file.dropLast(6)
        guard stem.count > 37, UUID(uuidString: String(stem.suffix(36))) != nil, stem.dropLast(36).last == "." else { return nil }
        return String(stem.dropLast(37))
    }
    /// "com.example.app.sfl3" → "com.example.app"
    static func recentsOwner(_ file: String) -> String? {
        let ext = (file as NSString).pathExtension
        return ext.hasPrefix("sfl") && ext.count <= 4 ? (file as NSString).deletingPathExtension : nil
    }

    func aiRules() -> [Rule] {
        var all = [Rule]()
        func add(_ base: URL, _ path: String, _ owner: String, _ kind: Kind, _ title: String? = nil, _ id: String? = nil) {
            all.append(Rule(url: base.appendingPathComponent(path), title: title ?? (path as NSString).lastPathComponent,
                            owner: owner, kind: kind, origin: .ai, ownerID: id))
        }
        let library = home.appendingPathComponent("Library")
        let profiles = [("Claude", "com.anthropic.claudefordesktop"), ("Codex", "com.openai.codex")]
        for (name, id) in profiles {
            for prefix in ["", "Default/"] {
                for cache in ["Cache", "Cache.noindex", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "GPUPersistentCache",
                              "ShaderCache", "GrShaderCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache",
                              "component_crx_cache", "extensions_crx_cache", "Shared Dictionary/cache"] {
                    add(library, "Application Support/\(name)/\(prefix)\(cache)", name + " 데스크톱", .cache, cache, id)
                }
                // Reports already written. The folder above also holds the settings of the reporter.
                add(library, "Application Support/\(name)/\(prefix)Crashpad/completed", name + " 데스크톱", .log, "오류 보고서", id)
            }
            add(library, "Caches/" + id, name + " 데스크톱", .cache, "앱 캐시", id)
            add(library, "Logs/" + id, name + " 데스크톱", .log, "앱 로그", id)
        }
        add(library, "Logs/Claude", "Claude 데스크톱", .log, "앱 로그", profiles[0].1)
        add(library, "Caches/claude-cli-nodejs", "Claude Code", .cache)
        for (base, owner) in [(claude, "Claude Code"), (codex, "Codex CLI")] {
            add(base, "cache", owner, .cache, "로컬 캐시")
            add(base, "history.jsonl", owner, .history, "입력 기록 전체")
        }
        add(claude, "debug", "Claude Code", .log, "디버그 로그")
        add(codex, "log", "Codex CLI", .log, "실행 로그")
        for (base, owner, isClaude) in [(claude.appendingPathComponent("projects"), "Claude Code", true),
                                        (codex.appendingPathComponent("sessions"), "Codex CLI", false),
                                        (codex.appendingPathComponent("archived_sessions"), "Codex CLI", false)] {
            guard physical(base), let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                        options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                if e.level > 8 { e.skipDescendants(); continue }
                // Long tool output is kept beside the transcript, in a folder named after the session. It stays when the transcript goes.
                if isClaude, e.level == 3, u.lastPathComponent == "tool-results", UUID(uuidString: u.deletingLastPathComponent().lastPathComponent) != nil {
                    e.skipDescendants()
                    let session = u.deletingLastPathComponent().lastPathComponent
                    let label = projectLabel(u, under: base)
                    all.append(Rule(url: u, title: label + " · 세션 " + String(session.suffix(8)) + " 도구 출력", owner: owner, kind: .history,
                                    origin: .ai, group: owner + " · " + label, tree: true))
                    continue
                }
                // Codex compresses older sessions to .jsonl.zst.
                let plain = !isClaude && u.pathExtension == "zst" ? u.deletingPathExtension() : u
                guard plain.pathExtension == "jsonl" else { continue }
                let stem = plain.deletingPathExtension().lastPathComponent
                let isSession = isClaude ? (UUID(uuidString: stem) != nil ||
                    (stem.hasPrefix("agent-") && u.deletingLastPathComponent().lastPathComponent == "subagents"))
                    : (stem.hasPrefix("rollout-") && UUID(uuidString: String(stem.suffix(36))) != nil)
                guard isSession else { continue }
                let title: String, group: String
                if isClaude {
                    let label = projectLabel(u, under: base)
                    let sessionType = stem.hasPrefix("agent-") ? "하위 에이전트" : "세션"
                    group = owner + " · " + label
                    title = label + " · " + sessionType + " " + String(stem.suffix(8))
                } else {
                    let day = String(stem.dropFirst(8).prefix(10))
                    group = owner + " · " + String(day.prefix(7))
                    let label = base.lastPathComponent == "archived_sessions" ? "보관 세션" : "세션"
                    title = day + " " + label + " · " + String(stem.suffix(8))
                }
                all.append(Rule(url: u, title: title, owner: owner, kind: .history, origin: .ai, group: group))
            }
        }
        return all
    }
    /// The project folder a Claude Code file sits in, without the home folder its name starts with.
    private func projectLabel(_ file: URL, under base: URL) -> String {
        let project = String(file.path.dropFirst(base.path.count + 1)).components(separatedBy: "/").first ?? ""
        let encodedHome = home.path.replacingOccurrences(of: "/", with: "-") + "-"
        return project.hasPrefix(encodedHome) ? String(project.dropFirst(encodedHome.count)) : project
    }
}
