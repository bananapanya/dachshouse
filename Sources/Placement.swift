import AppKit
import Foundation
import Security

// macOS lists any app it has seen, wherever the file sits. Placement separates real installs from loose copies.
enum Placement: String {
    case installed = "설치됨", loose = "설치 안 됨", build = "빌드 사본", web = "웹 바로가기", system = "macOS 기본"
    var stray: Bool { self == .loose || self == .build }
    var icon: String {
        switch self {
        case .installed: return "checkmark.seal"
        case .loose: return "app.dashed"
        case .build: return "hammer"
        case .web: return "globe"
        case .system: return "apple.logo"
        }
    }
    var explanation: String {
        switch self {
        case .installed: return "응용 프로그램 폴더에 설치됨"
        case .loose: return "설치 폴더 밖에 있는 앱입니다. 계속 사용하려면 응용 프로그램 폴더로 옮기세요."
        case .build: return "개발 도구의 빌드 결과입니다. 설치된 앱에는 영향을 주지 않습니다."
        case .web: return "브라우저가 만든 웹사이트 바로가기입니다."
        case .system: return "macOS 기본 앱"
        }
    }
    static func of(_ url: URL, bundle: String, stray: Bool, home: URL) -> Placement {
        let shortcuts = ["com.google.chrome.app.", "com.microsoft.edgemac.app.", "com.brave.browser.app.", "com.apple.safari.webapp.", "com.google.drivefs.shortcuts."]
        if shortcuts.contains(where: bundle.lowercased().hasPrefix) { return .web }
        guard stray else { return .installed }
        let buildNames: Set<String> = ["build", "target", "DerivedData", "dist", "out", "outputs", "Products"]
        var folder = url.deletingLastPathComponent()
        while folder.path.hasPrefix(home.path + "/") {
            if buildNames.contains(folder.lastPathComponent) || fm.fileExists(atPath: folder.appendingPathComponent(".git").path) { return .build }
            folder.deleteLastPathComponent()
        }
        return .loose
    }
}

/// Bundles that carry apps of their own. An app inside one is a part of it, as a helper is of its app:
/// without its updater a framework still looks whole, and the next build ships it that way.
private let carriers: Set<String> = ["app", "framework", "xpc", "bundle", "plugin", "appex", "kext", "xcarchive"]
func isStrayLocation(_ path: String, home: URL) -> Bool {
    guard path.hasSuffix(".app"), path.hasPrefix(home.path + "/") || path.hasPrefix("/Volumes/"),
          !path.hasPrefix(home.path + "/Library/") else { return false }
    let parents = path.split(separator: "/").dropLast()
    return !parents.contains { $0.hasPrefix(".") || carriers.contains((String($0) as NSString).pathExtension.lowercased()) || $0 == "node_modules" }
        && fm.fileExists(atPath: path + "/Contents/MacOS") // Simulator and device apps have no Contents folder.
}
func spotlightApps(home: URL) -> [URL] {
    let found = (try? runCommand(URL(fileURLWithPath: "/usr/bin/mdfind"), ["kMDItemContentType == 'com.apple.application-bundle'"]))
        .map { String(decoding: $0.data, as: UTF8.self).components(separatedBy: "\n") } ?? []
    let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }
    return Set(found + running).filter { isStrayLocation($0, home: home) }.sorted().map { URL(fileURLWithPath: $0) }
}
/// The App Group containers named in the signature, and the team that signed.
func signingFacts(for url: URL) -> (groups: [String], team: String?) {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return ([], nil) }
    var info: CFDictionary?
    let flags = SecCSFlags(rawValue: kSecCSRequirementInformation | kSecCSSigningInformation)
    guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess, let facts = info as NSDictionary? else { return ([], nil) }
    let rights = facts[kSecCodeInfoEntitlementsDict] as? [String: Any]
    return ((rights?["com.apple.security.application-groups"] as? [String] ?? []).filter(safeComponent),
            facts[kSecCodeInfoTeamIdentifier] as? String)
}
/// The maker's part of a bundle ID. Code hosts give every account the same first two parts, so one more is read there.
func vendorKey(_ id: String) -> String {
    let parts = id.lowercased().split(separator: ".")
    return parts.prefix(parts.count > 2 && ["github", "gitlab"].contains(parts[1]) ? 3 : 2).joined(separator: ".")
}
/// "UBF8T346G9.Office" → team "UBF8T346G9", rest "Office". "group.com.example.app" → no team, rest "com.example.app".
func groupParts(_ name: String) -> (team: String?, rest: String) {
    var rest = Substring(name), team: String?
    if rest.count > 11, rest.dropFirst(10).first == ".", rest.prefix(10).allSatisfy({ $0.isASCII && ($0.isNumber || $0.isUppercase) }) {
        team = String(rest.prefix(10))
        rest = rest.dropFirst(11)
    }
    if rest.lowercased().hasPrefix("group.") { rest = rest.dropFirst(6) }
    return (team, String(rest))
}
func embeddedIDs(in url: URL, owner: String, nested: [String] = []) -> [String] {
    // Helpers kept elsewhere in the bundle carry the app's ID in front all the same. Electron keeps its own in Frameworks.
    var ids = Set(nested.filter { $0.lowercased().hasPrefix(owner.lowercased() + ".") })
    for sub in ["PlugIns", "XPCServices", "Library/LoginItems"] {
        let folder = url.appendingPathComponent("Contents/" + sub)
        for part in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            // Bundled frameworks such as updaters are shared between vendors; require the app's own prefix.
            if let id = Bundle(url: part)?.bundleIdentifier, safeComponent(id), id.hasPrefix(owner + ".") { ids.insert(id) }
        }
    }
    return ids.sorted()
}
/// Bundle IDs of everything shipped inside an app. A service may be named after the product instead of the app that holds it.
func nestedIDs(in app: URL) -> [String] {
    let kinds: Set<String> = ["app", "xpc", "appex", "plugin", "bundle", "systemextension", "framework"]
    let folders = ["XPCServices", "PlugIns", "Extensions", "Helpers", "Library/LoginItems", "Library/LaunchServices", "Library/SystemExtensions",
                   "Frameworks", "SharedSupport", "Resources", "MacOS"]
    var ids = Set<String>()
    func collect(_ root: URL, _ depth: Int) {
        for folder in folders {
            let base = root.appendingPathComponent(folder)
            for name in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] where kinds.contains((name as NSString).pathExtension.lowercased()) {
                let part = base.appendingPathComponent(name)
                // A framework keeps its files in a version folder, without the Contents folder of other bundles.
                let inside = [part.appendingPathComponent("Contents"), part.appendingPathComponent("Versions/Current"), part]
                    .first { fm.fileExists(atPath: $0.appendingPathComponent("Info.plist").path) || fm.fileExists(atPath: $0.appendingPathComponent("Resources/Info.plist").path) } ?? part
                for plist in ["Info.plist", "Resources/Info.plist"] {
                    if let id = (NSDictionary(contentsOf: inside.appendingPathComponent(plist)) as? [String: Any])?["CFBundleIdentifier"] as? String, safeComponent(id) { ids.insert(id) }
                }
                if depth < 2 { collect(inside, depth + 1) }
            }
        }
    }
    collect(app.appendingPathComponent("Contents"), 0)
    return ids.sorted()
}
/// The folder electron-updater keeps downloads in. The packager writes its name beside the update address.
func updateFolder(of app: URL) -> String? {
    guard let text = try? String(contentsOf: app.appendingPathComponent("Contents/Resources/app-update.yml"), encoding: .utf8) else { return nil }
    let key = "updaterCacheDirName:"
    guard let line = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix(key) }) else { return nil }
    let name = line.dropFirst(key.count).trimmingCharacters(in: CharacterSet(charactersIn: " \t'\""))
    // The packager always ends the name this way. Anything else, such as another app's ID, is not taken at the manifest's word.
    return safeComponent(name) && name.lowercased().hasSuffix("-updater") ? name : nil
}
/// Vendor and folder an IDE on the IntelliJ platform uses under Application Support, Caches and Logs. The folder carries the version.
func workspaceFolder(of app: URL) -> String? {
    guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Resources/product-info.json")),
          let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let vendor = info["productVendor"] as? String, let folder = info["dataDirectoryName"] as? String,
          safeComponent(vendor), safeComponent(folder) else { return nil }
    return vendor + "/" + folder
}
func runsInside(_ path: String) -> Bool {
    NSWorkspace.shared.runningApplications.contains { app in
        guard let p = app.bundleURL?.resolvingSymlinksInPath().path else { return false }
        return p == path || p.hasPrefix(path + "/")
    }
}
/// Components owned by root. Shown for information; removing them needs the vendor's uninstaller.
func adminComponents(of app: MacApp) -> [URL] {
    guard !app.protected, !app.placement.stray else { return [] }
    return ["LaunchDaemons", "LaunchAgents", "PrivilegedHelperTools"].flatMap { sub in
        let root = URL(fileURLWithPath: "/Library/" + sub)
        return ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter {
            $0.lastPathComponent == app.bundle || $0.lastPathComponent.hasPrefix(app.bundle + ".")
        }
    }
}

/// Jobs launchd holds for the logged-in user.
enum LaunchJobs {
    static func end(_ label: String, _ file: URL) -> Bool? { end(label, file, run: launchctl) }
    /// A label is not proof: another file can load a job under the same one. launchd says which file it read.
    static func end(_ label: String, _ file: URL, run: ([String]) -> CommandResult?) -> Bool? {
        guard safeComponent(label), !label.lowercased().hasPrefix("com.apple.") else { return nil }
        for domain in ["gui", "user"] {
            let target = domain + "/" + String(getuid()) + "/" + label
            guard let found = run(["print", target]), found.code == 0, source(String(decoding: found.data, as: UTF8.self)) == file.path else { continue }
            // A job that ends while it is being asked to is an error here, so what counts is that launchd no longer knows it.
            return run(["bootout", target])?.code == 0 || run(["print", target])?.code == unknown
        }
        return nil
    }
    /// What launchctl exits with for a job that is not there.
    static let unknown: Int32 = 113
    static func source(_ text: String) -> String? {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("path = ") }.map { String($0.dropFirst("path = ".count)) }
    }
    private static func launchctl(_ arguments: [String]) -> CommandResult? {
        try? runCommand(URL(fileURLWithPath: "/bin/launchctl"), arguments, env: utf8Environment)
    }
}

/// IDs of the system extensions and drivers macOS has installed. They stay after their app is deleted.
func systemExtensions(in root: URL = URL(fileURLWithPath: "/Library/SystemExtensions")) -> [String] {
    ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).flatMap { folder in
        ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["systemextension", "dext"].contains($0.pathExtension) }
            .map { $0.deletingPathExtension().lastPathComponent }
    }
}
/// Extensions from the maker of `app`. Homebrew does not turn them off, and only their own app can.
func systemExtensions(of app: MacApp, among ids: [String] = systemExtensions()) -> [String] {
    let vendor = app.bundleKey.split(separator: ".").prefix(2).joined(separator: ".")
    guard vendor.contains(".") else { return [] }
    return Set(ids.filter { $0.lowercased().hasPrefix(vendor + ".") }).sorted()
}

extension Layout {
    /// IDs that belong to macOS or its developer tools without saying so in an app this one lists.
    /// Shortcuts keeps the names it had before Apple bought it.
    /// The app a person would recognize behind each maker, so that a caution can say which one may still use a file.
    static func makerNames(_ apps: [MacApp]) -> [String: String] {
        var names = [String: String]()
        for app in apps {
            for id in [app.bundle] + app.embedded + app.nested where names[vendorKey(id)] == nil { names[vendorKey(id)] = app.name }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, let name = app.localizedName, names[vendorKey(id)] == nil { names[vendorKey(id)] = name }
        }
        return names
    }
    static func sameMaker(_ name: String?) -> String { name.map { "같은 제작사 앱 있음 · " + $0 } ?? "같은 제작사의 구성 요소 있음" }
    /// Where electron-updater keeps downloads, one folder per app: under Caches now, and under Application Support in the versions before.
    static let updateDownloads = ["Caches", "Application Support/Caches"]
    /// "com.apple.WebKit.GPU+com.example.app" → "com.example.app". WebKit's helper processes keep a cache for each app that shows web content.
    /// Any other name is the ID itself; one with a "+" that WebKit did not write names nobody.
    static func cacheClient(_ name: String) -> String? {
        guard let plus = name.firstIndex(of: "+") else { return name }
        return name.hasPrefix("com.apple.WebKit.") ? String(name[name.index(after: plus)...]) : nil
    }
    /// Crash reporters that many apps carry. Each keeps one folder per app, named by bundle ID, so the folder above them has no single owner.
    static let crashFolders: [(String, Kind)] = [("Caches/com.plausiblelabs.crashreporter.data", .cache), ("Caches/com.crashlytics.data", .cache),
                                                 ("Application Support/com.bugsnag.Bugsnag", .cache)]
    static let systemOwned = ["com.apple.", "org.swift.", "org.llvm.", "org.cups.", "is.workflow."]
    /// True only when nothing is at the path. One that cannot be read, as without Full Disk Access, counts as present.
    func missing(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }
    struct Agent {
        let url: URL
        let label: String
        let program: String
        /// The file an interpreter was told to run. `/bin/sh` is always there; the script may not be.
        var script: String?
    }
    private static let interpreters: Set<String> = ["/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/python3", "/usr/bin/ruby", "/usr/bin/perl",
                                                    "/usr/bin/osascript", "/usr/bin/open"]
    private var agentFiles: [URL] {
        // Built from the home folder so that a path reads the same here as in every other rule.
        let folder = home.appendingPathComponent("Library/LaunchAgents")
        return names(in: folder).filter { $0.hasSuffix(".plist") }.map { folder.appendingPathComponent($0) }
    }
    private func agent(_ url: URL) -> Agent? {
        guard let data = try? Data(contentsOf: url),
              let doc = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        let arguments = doc["ProgramArguments"] as? [String] ?? []
        guard let program = doc["Program"] as? String ?? arguments.first, program.hasPrefix("/") else { return nil }
        // Only a path given as the first argument. After an option such as -c it may be a whole command line.
        let script = Self.interpreters.contains(program) && arguments.count > 1 && arguments[1].hasPrefix("/") ? arguments[1] : nil
        return Agent(url: url, label: doc["Label"] as? String ?? url.deletingPathExtension().lastPathComponent, program: program, script: script)
    }
    func launchAgents() -> [Agent] { agentFiles.compactMap(agent) }
    /// The label of the agent in a file about to be moved, read while the file is still there.
    func agentLabel(_ file: URL) -> String? {
        let folder = home.appendingPathComponent("Library/LaunchAgents").path
        return file.deletingLastPathComponent().path == folder && file.pathExtension == "plist" ? agent(file)?.label : nil
    }
    /// Moving the file does not stop the job: launchd keeps what it read at login, and may start it again until the next one.
    func endMovedAgent(_ label: String?, _ file: URL, in report: inout TrashReport) {
        guard let label, let ended = endAgent(label, file) else { return }
        report.notes.append(ended ? "자동 실행 해제 · " + label : "자동 실행을 끄지 못했습니다. 로그아웃하면 꺼집니다 · " + label)
    }
    /// Agents whose program this app could not work out. They are taken to be running, like anything else that cannot be checked.
    func opaqueAgents() -> [String] {
        agentFiles.filter { agent($0) == nil }.map { $0.deletingPathExtension().lastPathComponent }
    }
    /// True only when what the agent starts is known to be gone. A disk that is not connected looks the same, so it does not count.
    func dead(_ agent: Agent) -> Bool { lost(agent) != nil }
    /// The path that makes an agent dead.
    func lost(_ agent: Agent) -> String? {
        [agent.program, agent.script].compactMap { $0 }.first { missing($0) && !$0.hasPrefix("/Volumes/") }
    }

    /// Bundle IDs of plug-ins, which keep settings and data like an app but are loaded by another one and are in no list of apps.
    func pluginIDs() -> [String] {
        let subs = ["Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/HAL", "Audio/Plug-Ins/CLAP",
                    "QuickLook", "PreferencePanes", "Screen Savers", "Input Methods", "Internet Plug-Ins", "Spotlight", "Services", "Extensions",
                    "Java/JavaVirtualMachines"]
        let roots = [home.appendingPathComponent("Library")] + (home == userHome ? [URL(fileURLWithPath: "/Library")] : [])
        return roots.flatMap { root in
            subs.flatMap { sub in
                names(in: root.appendingPathComponent(sub)).compactMap { name in
                    let info = root.appendingPathComponent(sub + "/" + name + "/Contents/Info.plist")
                    return (NSDictionary(contentsOf: info) as? [String: Any])?["CFBundleIdentifier"] as? String
                }
            }
        }
    }

    /// `wanted` limits the vendor caches that are measured to the given paths. A move asks only about what was selected.
    func leftovers(apps: [MacApp], only wanted: Set<String>? = nil) -> [Rule] {
        let ids = Set((apps.flatMap { [$0.bundle] + $0.embedded + $0.nested } + pluginIDs()).map { $0.lowercased() } +
                      NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
        let vendors = Set(ids.map(vendorKey))
        let teams = Set(apps.compactMap { $0.team?.uppercased() })
        let declared = Set(apps.flatMap(\.groups).map { $0.lowercased() })
        // A background service keeps data under its own ID without any app. Only that ID: a helper often outlives its app.
        let services = Set(serviceNames().map { $0.lowercased() })
        let library = home.appendingPathComponent("Library")
        var result = [Rule]()
        func add(_ url: URL, _ title: String, _ owner: String, _ software: String, _ caution: String? = nil, why: String, measured: Usage? = nil) {
            result.append(Rule(url: url, title: title, owner: owner, kind: .leftover, origin: .leftover, group: software, caution: caution,
                               reason: why, measured: measured))
        }
        let makers = Self.makerNames(apps)
        // com.adobe.ccd.helper → adobe: one vendor scatters files over many folders, so name them as one thing.
        func software(_ id: String) -> String {
            let parts = id.split(separator: ".").map(String.init)
            guard parts.count > 1 else { return id }
            return parts.count > 2 && ["github", "gitlab"].contains(parts[1].lowercased()) ? parts[2] : parts[1]
        }
        let reverseDNS = #"^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+){2,}$"#
        // Apps in a search folder on a disk that is not connected are not in the list, but their data is still here.
        let away = appRoots.first { $0.path.hasPrefix("/Volumes/") && missing($0.path) }?.pathComponents.dropFirst(2).first
        let unplugged = away != nil
        let unowned = "이 ID를 쓰는 앱·서비스 없음"
        let shared = Set(Self.crashFolders.map { $0.0.lowercased() })
        // JetBrains is not one of the fixed tool caches: Local History is in there, so the folder is never offered whole.
        let tools = Set(Self.toolCaches.compactMap { $0.path.hasPrefix("Library/Caches/") ? $0.path.split(separator: "/")[2].lowercased() : nil } + ["jetbrains"])
        /// Whether an ID still has an owner: an app in the list or running, a service, an app macOS knows elsewhere,
        /// and for anything but a cache or a log, any app from the same maker.
        func owned(_ name: String, data: Bool) -> Bool {
            let key = name.lowercased()
            return Self.systemOwned.contains(where: key.hasPrefix) || key.contains("com.apple.")
                || ids.contains(where: { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") })
                || services.contains(where: { key == $0 || key.hasPrefix($0 + ".") })
                || (data && vendors.contains(vendorKey(name)))
                // An app in the Trash is still known to macOS. Its files are what this list is for.
                || registeredCopies(name).contains { !missing($0.path) && !inTrash($0.path) }
        }
        func note(_ name: String) -> String? {
            vendors.contains(vendorKey(name)) ? Self.sameMaker(makers[vendorKey(name)]) : away.map { "연결 안 된 디스크 ‘" + $0 + "’의 앱 것일 수 있음" }
        }
        func isID(_ name: String) -> Bool { name.range(of: reverseDNS, options: .regularExpression) != nil }
        // Folders that name their owner by bundle ID. `data` is false where everything can be made again.
        struct Place {
            let sub: String
            let label: String
            var data = true
            /// False where the name proves nothing by itself. See the settings below.
            var alone = true
            var id: (String) -> String? = { $0 }
        }
        func without(_ suffix: String, required: Bool = true) -> (String) -> String? {
            { $0.hasSuffix(suffix) ? String($0.dropLast(suffix.count)) : required ? nil : $0 }
        }
        let recents = "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        // The temporary folder is not among these: build tools and servers fill it with dotted names of their own.
        let places = [
            Place(sub: "Caches", label: "캐시", data: false), Place(sub: "Logs", label: "로그", data: false),
            Place(sub: "Application Support", label: "앱 데이터"),
            Place(sub: "HTTPStorages", label: "웹 저장소", id: without(".binarycookies", required: false)),
            Place(sub: "WebKit", label: "웹 데이터"),
            Place(sub: "Saved Application State", label: "창 상태", id: without(".savedState")),
            Place(sub: "Containers", label: "샌드박스 데이터"),
            Place(sub: "Cookies", label: "쿠키", id: without(".binarycookies")),
            Place(sub: recents, label: "최근 문서 목록", id: Self.recentsOwner),
            Place(sub: "", label: "앱 임시 캐시", data: false, id: Self.cacheClient),
        ] + Self.crashFolders.map { Place(sub: $0.0, label: "오류 기록", data: false) } + [
            // Any program can save settings under any name, so a settings file alone does not say an app was here.
            // It is listed when the same ID was left in one of the folders above, which macOS or the app names after the app.
            Place(sub: "Preferences", label: "설정", alone: false, id: without(".plist")),
            Place(sub: "Preferences/ByHost", label: "설정", alone: false, id: Self.hostDomain),
        ]
        // The first place each ID was left in. A settings file names it as what it was listed by.
        var orphans = [String: String]()
        for place in places {
            let folder = place.sub.isEmpty ? userCache : library.appendingPathComponent(place.sub)
            for full in names(in: folder) where !full.hasPrefix(".") {
                guard let name = place.id(full), isID(name), !(place.sub == "Caches" && tools.contains(name.lowercased())),
                      !shared.contains((place.sub + "/" + full).lowercased()),
                      // An updater's folder is named by the packager and may read like an ID. It is judged further down, by what it holds.
                      !(place.sub == "Caches" && full.lowercased().hasSuffix("-updater")),
                      place.alone || orphans[name.lowercased()] != nil, !owned(name, data: place.data) else { continue }
                // Not an owner, but it does say the app was here and who removed it.
                let trashed = registeredCopies(name).contains { !missing($0.path) && inTrash($0.path) }
                let why = !place.alone ? "같은 ID의 " + (orphans[name.lowercased()] ?? "") + "도 남음" : trashed ? "앱이 휴지통에 있음" : unowned
                if orphans[name.lowercased()] == nil { orphans[name.lowercased()] = place.label }
                // A cache WebKit keeps for the app carries the service in front of the ID, and three of them share one ID.
                add(folder.appendingPathComponent(full), full.hasPrefix(name) ? name : full, place.label, software(name), note(name), why: why)
            }
        }
        // Group containers are named after a team or a group, not an app. Only the two forms that say who made them are judged.
        for (sub, label) in [("Group Containers", "공유 데이터"), ("Application Scripts", "스크립트 폴더")] {
            for full in names(in: library.appendingPathComponent(sub)) where !full.hasPrefix(".") {
                let key = full.lowercased(), parts = groupParts(full)
                let grouped = parts.team != nil || key.hasPrefix("group.")
                guard !declared.contains(key), !key.contains("apple"), !Self.systemOwned.contains(where: parts.rest.lowercased().hasPrefix) else { continue }
                if let team = parts.team {
                    // Any app signed by the team may read the folder, whatever the rest of the name says.
                    guard !teams.contains(team), !(isID(parts.rest) && owned(parts.rest, data: true)) else { continue }
                } else {
                    // Without a team only a full ID can be matched to an app. A plain ID here is a sandboxed app's script folder.
                    guard grouped || sub == "Application Scripts", isID(parts.rest), !owned(parts.rest, data: true) else { continue }
                }
                let named = isID(parts.rest) ? software(parts.rest) : parts.rest
                add(library.appendingPathComponent(sub + "/" + full), full, label, named, isID(parts.rest) ? note(parts.rest) : unplugged ? note("") : nil,
                    why: parts.team.map { "서명 팀 " + $0 + "의 앱 없음" } ?? (grouped ? "이 그룹을 쓰는 앱 없음" : unowned))
            }
        }
        // Updates downloaded for an app that is gone. The folder is named by the packager, so an app is matched by what its manifest says.
        func letters(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
        // An app can run from a folder the list does not cover. Its updater's folder is as much in use as a listed app's.
        let running = NSWorkspace.shared.runningApplications
        let updating = Set((apps.compactMap(\.updates) + running.compactMap { $0.bundleURL.flatMap(updateFolder) }).map { $0.lowercased() })
        let spelled = Set((apps.flatMap { [$0.name, $0.fileName] + $0.bundle.components(separatedBy: ".") } + running.flatMap { app in
            [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 } + (app.bundleIdentifier?.components(separatedBy: ".") ?? [])
        }).map(letters))
        for root in Self.updateDownloads {
            let downloads = library.appendingPathComponent(root)
            for full in names(in: downloads) where full.lowercased().hasSuffix("-updater") && !full.hasPrefix(".") && !updating.contains(full.lowercased()) {
                let folder = downloads.appendingPathComponent(full), stem = String(full.dropLast("-updater".count))
                // Written by the updater itself. Without it the name alone would be all there is to go by.
                guard Stamp(folder.appendingPathComponent("pending/update-info.json").path)?.regular == true, !spelled.contains(letters(stem)) else { continue }
                add(folder, stem + " 업데이트", "업데이트 파일", stem, note(""), why: "이 폴더를 쓰는 앱 없음")
            }
        }
        // Vendor-named caches such as Caches/Adobe survive the app. Report large ones no remaining app could own.
        let owners = ids.union(apps.flatMap { [$0.name.lowercased(), $0.fileName.lowercased()] })
        let named = names(in: library.appendingPathComponent("Caches")).filter { !$0.hasPrefix(".") }
            .map { library.appendingPathComponent("Caches/" + $0) }.filter { url in
            let key = url.lastPathComponent.lowercased()
            // An updater's folder was judged above. An installed app's is not a leftover however large the download in it.
            return !url.lastPathComponent.contains(".") && !tools.contains(key) && !key.hasPrefix("claude") && !key.hasSuffix("-updater")
                && !owners.contains(where: { $0.contains(key) }) && physical(url) && wanted?.contains(url.path) != false
        }
        // Measured together, and once: the row shows this size instead of walking the folder again.
        for (url, usage) in zip(named, parallelMap(named) { Usage($0) }) where usage.bytes >= 100_000_000 {
            add(url, url.lastPathComponent + " 캐시", "캐시", url.lastPathComponent, why: "이름이 같은 앱 없음", measured: usage)
        }
        for agent in launchAgents() where !agent.label.hasPrefix("com.apple.") {
            guard let gone = lost(agent) else { continue }
            add(agent.url, agent.label, "자동 실행", software(agent.label), why: "실행할 파일 없음 · " + (gone as NSString).abbreviatingWithTildeInPath)
        }
        // Test runs often leave a throwaway settings file named with a UUID.
        let testName = #"^.+[-._][0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\.plist$"#
        let known = Set(result.map(\.url.path))
        for file in names(in: library.appendingPathComponent("Preferences")) where !file.lowercased().hasPrefix("com.apple.")
            && file.range(of: testName, options: .regularExpression) != nil {
            let url = library.appendingPathComponent("Preferences/" + file), name = String(file.dropLast(6))
            if !known.contains(url.path) { add(url, name, "테스트 설정", String(name.dropLast(37)), why: "이름 끝에 UUID가 붙은 설정") }
        }
        // Spellings differ between folders (Adobe, adobe). Prefer a capitalized one.
        var display = ["operasoftware": "Opera", "graalvm": "GraalVM", "kts": "Kotlin"]
        for name in result.compactMap(\.group).sorted() where name.first?.isUppercase == true {
            display[name.lowercased()] = display[name.lowercased()] ?? name
        }
        return result.map { rule in
            var rule = rule
            let name = rule.group ?? ""
            rule.group = display[name.lowercased()] ?? (name.prefix(1).uppercased() + name.dropFirst())
            return rule
        }
    }
}
