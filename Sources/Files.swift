import AppKit
import Darwin
import Foundation

let fm = FileManager.default
let userHome = fm.homeDirectoryForCurrentUser.standardizedFileURL
let applicationID = "local.dachshouse.DachsHouse"
func shortPath(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
func diskText(_ n: Int64) -> String {
    n == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: n, countStyle: .decimal)
}
func changeText(_ n: Int64) -> String { n == 0 ? "변화 없음" : (n > 0 ? "+" : "−") + diskText(abs(n)) }

struct Stamp: Equatable {
    var device: Int32
    var inode: UInt64
    var seconds: Int
    var nanos: Int
    var kind: UInt16
    init?(_ path: String) {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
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
    init(_ url: URL) {
        let r = ds_measure(url.path)
        bytes = r.bytes
        partial = r.incomplete != 0
    }
    var text: String { diskText(bytes) + (partial ? "+" : "") }
}
func physical(_ url: URL) -> Bool {
    let u = url.standardizedFileURL
    return u.resolvingSymlinksInPath().path == u.path
}
func safeComponent(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && name != ".."
}

struct MacApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundle: String
    let version: String
    let modified: Date?
    let protected: Bool
    let source: InstallSource
    var id: String { url.path }
}
struct Layout {
    var home = userHome
    var appRoots: [URL]
    var brewPrefixes: [URL]
    var temp: URL
    var claude: URL
    var codex: URL
    init(home: URL = userHome, roots: [URL]? = nil, temp: URL? = nil) {
        self.home = home
        brewPrefixes = home.path == userHome.path ? CaskCatalog.standard : []
        appRoots = roots ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                             home.appendingPathComponent("App"), URL(fileURLWithPath: "/System/Applications")]
        self.temp = temp ?? fm.temporaryDirectory.resolvingSymlinksInPath()
        func agentRoot(_ key: String, _ fallback: String) -> URL {
            if home == userHome, let value = ProcessInfo.processInfo.environment[key], value.hasPrefix("/") {
                return URL(fileURLWithPath: value).standardizedFileURL
            }
            return home.appendingPathComponent(fallback)
        }
        claude = agentRoot("CLAUDE_CONFIG_DIR", ".claude")
        codex = agentRoot("CODEX_HOME", ".codex")
    }
    func inventory() -> [MacApp] {
        var seen = Set<String>(), result = [MacApp]()
        let catalog = CaskCatalog(prefixes: brewPrefixes)
        for base in appRoots {
            guard let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                                        options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                let ext = u.pathExtension.lowercased()
                if ext == "app" {
                    e.skipDescendants()
                    guard seen.insert(u.standardizedFileURL.path).inserted,
                          let b = Bundle(url: u), let ident = b.bundleIdentifier, safeComponent(ident) else { continue }
                    let info = b.infoDictionary ?? [:]
                    let name = (b.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                        ?? (info["CFBundleDisplayName"] as? String) ?? u.deletingPathExtension().lastPathComponent
                    let source = identifySource(u, catalog: catalog)
                    let immutable = source.channel == .system || u.path.hasPrefix("/System/") || !physical(u) || ident == applicationID
                    result.append(MacApp(url: u, name: name, bundle: ident,
                                         version: info["CFBundleShortVersionString"] as? String ?? "—",
                                         modified: (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                                         protected: immutable, source: source))
                } else if e.level >= 6 || (try? u.resourceValues(forKeys: [.isPackageKey]).isPackage) == true {
                    e.skipDescendants()
                }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
enum Kind: String, CaseIterable {
    case app = "앱 본체", cache = "캐시", temp = "임시 파일", log = "로그", history = "기록", data = "사용자 데이터", prefs = "설정", leftover = "잔여 후보"
    var symbol: String {
        switch self {
        case .app: return "app"
        case .cache: return "square.3.layers.3d"
        case .temp: return "clock"
        case .log: return "list.bullet.rectangle"
        case .history: return "text.bubble"
        case .data: return "folder"
        case .prefs: return "slider.horizontal.3"
        case .leftover: return "shippingbox"
        }
    }
    var disposable: Bool { self == .cache || self == .log || self == .temp }
}
enum Origin: Hashable { case app(String), ai, leftover }
struct Candidate: Identifiable {
    var url: URL
    var title: String
    var owner: String
    var kind: Kind
    var stamp: Stamp
    var size: Usage
    var origin: Origin
    var ownerID: String?
    var id: String { url.path }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(stamp.seconds)) }
}
struct Rule {
    var url: URL
    var title: String
    var owner: String
    var kind: Kind
    var origin: Origin
    var ownerID: String?
    func item() -> Candidate? {
        guard let stamp = Stamp(url.path), stamp.regular || stamp.directory, physical(url) else { return nil }
        return Candidate(url: url, title: title, owner: owner, kind: kind, stamp: stamp,
                         size: Usage(url), origin: origin, ownerID: ownerID)
    }
}
extension Layout {
    func appRules(_ app: MacApp, apps: [MacApp]) -> [Rule] {
        guard !app.protected else { return [] }
        func rule(_ url: URL, _ title: String, _ kind: Kind) -> Rule {
            Rule(url: url, title: title, owner: app.name, kind: kind, origin: .app(app.id), ownerID: app.bundle)
        }
        var list = app.source.cask == nil && !app.source.manual ? [rule(app.url, app.name, .app)] : []
        guard apps.filter({ $0.bundle == app.bundle }).count == 1 else { return list }
        if home == userHome {
            let other = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundle).contains { url in
                url.resolvingSymlinksInPath().path != app.url.resolvingSymlinksInPath().path && fm.fileExists(atPath: url.path)
            }
            if other { return list }
        }
        let lib = home.appendingPathComponent("Library")
        let id = app.bundle
        let specs: [(String, Kind)] = [("Caches/" + id, .cache), ("Logs/" + id, .log),
            ("Preferences/" + id + ".plist", .prefs), ("Application Support/" + id, .data),
            ("HTTPStorages/" + id, .data), ("HTTPStorages/" + id + ".binarycookies", .data),
            ("WebKit/" + id, .data), ("Saved Application State/" + id + ".savedState", .data),
            ("Containers/" + id, .data)]
        for (rel, kind) in specs {
            let u = lib.appendingPathComponent(rel)
            list.append(rule(u, rel.components(separatedBy: "/")[0], kind))
        }
        // Conventional display names can also be shared vendor folders. Only map verified product profiles.
        let profiles = ["com.anthropic.claudefordesktop": "Claude", "com.openai.codex": "Codex",
                        "com.microsoft.VSCode": "Code", "com.google.Chrome": "Google/Chrome"]
        if let profile = profiles[id] {
            list.append(rule(lib.appendingPathComponent("Application Support/" + profile), profile + " 로컬 프로필", .data))
        }
        list.append(rule(temp.appendingPathComponent(id), "앱 임시 파일", .temp))
        return list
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
                for cache in ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "GPUPersistentCache"] {
                    add(library, "Application Support/\(name)/\(prefix)\(cache)", name + " 데스크톱", .cache, cache, id)
                }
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
                guard u.pathExtension == "jsonl" else { continue }
                let stem = u.deletingPathExtension().lastPathComponent
                let isSession = isClaude ? (UUID(uuidString: stem) != nil ||
                    (stem.hasPrefix("agent-") && u.deletingLastPathComponent().lastPathComponent == "subagents"))
                    : (stem.hasPrefix("rollout-") && UUID(uuidString: String(stem.suffix(36))) != nil)
                guard isSession else { continue }
                let title: String
                if isClaude {
                    let project = String(u.path.dropFirst(base.path.count + 1)).components(separatedBy: "/").first ?? ""
                    let encodedHome = home.path.replacingOccurrences(of: "/", with: "-") + "-"
                    let label = project.hasPrefix(encodedHome) ? String(project.dropFirst(encodedHome.count)) : project
                    let sessionType = stem.hasPrefix("agent-") ? "하위 에이전트" : "세션"
                    title = label + " · " + sessionType + " " + String(stem.suffix(8))
                } else {
                    let day = String(stem.dropFirst(8).prefix(10))
                    let label = base.lastPathComponent == "archived_sessions" ? "보관 세션" : "세션"
                    title = day + " " + label + " · " + String(stem.suffix(8))
                }
                all.append(Rule(url: u, title: title, owner: owner, kind: .history, origin: .ai))
            }
        }
        return all
    }

    func leftovers(apps: [MacApp]) -> [Rule] {
        let ids = Set(apps.map { $0.bundle.lowercased() } +
                      NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
        var result = [Rule]()
        for sub in ["Caches", "Logs"] {
            let root = home.appendingPathComponent("Library/" + sub)
            for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                let name = url.lastPathComponent, key = name.lowercased()
                guard name.range(of: #"^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+){2,}$"#, options: .regularExpression) != nil,
                      !["com.apple.", "org.swift.", "org.llvm."].contains(where: key.hasPrefix), !ids.contains(where: { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }),
                      NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) == nil else { continue }
                result.append(Rule(url: url, title: name, owner: sub, kind: .leftover, origin: .leftover))
            }
        }
        return result
    }
}
