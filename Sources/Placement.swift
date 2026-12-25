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

func isStrayLocation(_ path: String, home: URL) -> Bool {
    guard path.hasSuffix(".app"), path.hasPrefix(home.path + "/") || path.hasPrefix("/Volumes/"),
          !path.hasPrefix(home.path + "/Library/") else { return false }
    let parents = path.split(separator: "/").dropLast()
    return !parents.contains { $0.hasPrefix(".") || $0.hasSuffix(".app") || $0 == "node_modules" }
        && fm.fileExists(atPath: path + "/Contents/MacOS") // Simulator and device apps have no Contents folder.
}
func spotlightApps(home: URL) -> [URL] {
    let found = (try? runCommand(URL(fileURLWithPath: "/usr/bin/mdfind"), ["kMDItemContentType == 'com.apple.application-bundle'"]))
        .map { String(decoding: $0.data, as: UTF8.self).components(separatedBy: "\n") } ?? []
    let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }
    return Set(found + running).filter { isStrayLocation($0, home: home) }.sorted().map { URL(fileURLWithPath: $0) }
}
func appGroups(for url: URL) -> [String] {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return [] }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSRequirementInformation), &info) == errSecSuccess,
          let rights = (info as NSDictionary?)?[kSecCodeInfoEntitlementsDict] as? [String: Any] else { return [] }
    return (rights["com.apple.security.application-groups"] as? [String] ?? []).filter(safeComponent)
}
func embeddedIDs(in url: URL, owner: String) -> [String] {
    var ids = Set<String>()
    for sub in ["PlugIns", "XPCServices", "Library/LoginItems"] {
        let folder = url.appendingPathComponent("Contents/" + sub)
        for part in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            // Bundled frameworks such as updaters are shared between vendors; require the app's own prefix.
            if let id = Bundle(url: part)?.bundleIdentifier, safeComponent(id), id.hasPrefix(owner + ".") { ids.insert(id) }
        }
    }
    return ids.sorted()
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
    /// True only when nothing is at the path. One that cannot be read, as without Full Disk Access, counts as present.
    func missing(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }
    struct Agent { let url: URL; let label: String; let program: String }
    func launchAgents() -> [Agent] {
        let root = home.appendingPathComponent("Library/LaunchAgents")
        return ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).compactMap { url in
            guard url.pathExtension == "plist", let data = try? Data(contentsOf: url),
                  let doc = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let program = doc["Program"] as? String ?? (doc["ProgramArguments"] as? [String])?.first,
                  program.hasPrefix("/") else { return nil }
            return Agent(url: url, label: doc["Label"] as? String ?? url.lastPathComponent, program: program)
        }
    }

    /// `wanted` limits the vendor caches that are measured to the given paths. A move asks only about what was selected.
    func leftovers(apps: [MacApp], only wanted: Set<String>? = nil) -> [Rule] {
        let ids = Set(apps.map { $0.bundle.lowercased() } +
                      NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
        func vendor(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
        let vendors = Set(ids.map(vendor))
        // A background service keeps data under its own ID without any app. Only that ID: a helper often outlives its app.
        let services = Set(serviceNames().map { $0.lowercased() })
        let library = home.appendingPathComponent("Library")
        func children(_ sub: String) -> [URL] {
            (try? fm.contentsOfDirectory(at: library.appendingPathComponent(sub), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        }
        var result = [Rule]()
        func add(_ url: URL, _ title: String, _ owner: String, _ software: String, _ caution: String? = nil, measured: Usage? = nil) {
            result.append(Rule(url: url, title: title, owner: owner, kind: .leftover, origin: .leftover, group: software, caution: caution, measured: measured))
        }
        let labels = ["Caches": "캐시", "Logs": "로그", "Application Support": "앱 데이터", "HTTPStorages": "웹 저장소",
                      "WebKit": "웹 데이터", "Saved Application State": "창 상태"]
        // com.adobe.ccd.helper → adobe: one vendor scatters files over many folders, so name them as one thing.
        func software(_ id: String) -> String {
            let parts = id.split(separator: ".").map(String.init)
            guard parts.count > 1 else { return id }
            return parts.count > 2 && ["github", "gitlab"].contains(parts[1].lowercased()) ? parts[2] : parts[1]
        }
        let reverseDNS = #"^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+){2,}$"#
        // Apps in a search folder on a disk that is not connected are not in the list, but their data is still here.
        let unplugged = appRoots.contains { $0.path.hasPrefix("/Volumes/") && missing($0.path) }
        for sub in ["Caches", "Logs", "Application Support", "HTTPStorages", "WebKit", "Saved Application State"] {
            for url in children(sub) {
                let full = url.lastPathComponent
                let name = [".savedState", ".binarycookies"].reduce(full) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 }
                let key = name.lowercased()
                guard name.range(of: reverseDNS, options: .regularExpression) != nil,
                      !["com.apple.", "org.swift.", "org.llvm."].contains(where: key.hasPrefix),
                      !ids.contains(where: { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }),
                      !services.contains(where: { key == $0 || key.hasPrefix($0 + ".") }),
                      // Outside caches and logs this is real data, so any sibling app from the same vendor rules it out.
                      sub == "Caches" || sub == "Logs" || !vendors.contains(vendor(name)),
                      NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) == nil else { continue }
                add(url, name, labels[sub] ?? sub, software(name), vendors.contains(vendor(name)) ? "설치된 앱이 쓰는 파일일 수 있음"
                    : unplugged ? "연결되지 않은 디스크의 앱이 쓰는 파일일 수 있음" : nil)
            }
        }
        // Vendor-named caches such as Caches/Adobe survive the app. Report large ones no remaining app could own.
        let owners = ids.union(apps.flatMap { [$0.name.lowercased(), $0.fileName.lowercased()] })
        let tools = Set(Self.toolCaches.map { ($0.path as NSString).lastPathComponent.lowercased() })
        let named = children("Caches").filter { url in
            let key = url.lastPathComponent.lowercased()
            return !url.lastPathComponent.contains(".") && !tools.contains(key) && !key.hasPrefix("claude")
                && !owners.contains(where: { $0.contains(key) }) && physical(url) && wanted?.contains(url.path) != false
        }
        // Measured together, and once: the row shows this size instead of walking the folder again.
        for (url, usage) in zip(named, parallelMap(named) { Usage($0) }) where usage.bytes >= 100_000_000 {
            add(url, url.lastPathComponent + " 캐시", "캐시", url.lastPathComponent, measured: usage)
        }
        for agent in launchAgents() where missing(agent.program)
            && !agent.program.hasPrefix("/Volumes/") && !agent.label.hasPrefix("com.apple.") {
            add(agent.url, agent.label + " · 실행할 앱이 없는 자동 실행", "자동 실행", software(agent.label))
        }
        // Test runs often leave a throwaway settings file named with a UUID.
        let testName = #"^.+[-._][0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\.plist$"#
        for url in children("Preferences") where !url.lastPathComponent.lowercased().hasPrefix("com.apple.")
            && url.lastPathComponent.range(of: testName, options: .regularExpression) != nil {
            let name = url.deletingPathExtension().lastPathComponent
            add(url, name, "테스트 설정", String(name.dropLast(37)))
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
