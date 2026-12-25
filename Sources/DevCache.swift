import Foundation

func parallelMap<T, R>(_ input: [T], _ body: (T) -> R) -> [R] {
    var output = [R?](repeating: nil, count: input.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: input.count) { i in
        let value = body(input[i])
        lock.lock(); output[i] = value; lock.unlock()
    }
    return output.compactMap { $0 }
}

extension Layout {
    struct ToolCache { let path: String; let title: String; var kind = Kind.cache; var group: String? }
    static let toolCaches = [
        ToolCache(path: ".npm/_cacache", title: "npm 다운로드", group: "npm"), ToolCache(path: ".npm/_npx", title: "npx 실행 도구", group: "npm"),
        ToolCache(path: ".cache/uv", title: "uv 패키지"), ToolCache(path: "Library/Caches/pip", title: "pip 패키지"),
        ToolCache(path: "Library/Caches/Yarn", title: "Yarn 패키지", group: "Yarn"), ToolCache(path: ".yarn/berry/cache", title: "Yarn Berry 패키지", group: "Yarn"),
        ToolCache(path: "Library/Caches/pnpm", title: "pnpm 메타데이터", group: "pnpm"),
        // Projects hold hard links into the store, so their node_modules keep working without it.
        ToolCache(path: "Library/pnpm/store", title: "pnpm 저장소", kind: .deps, group: "pnpm"),
        ToolCache(path: ".npm/_logs", title: "npm 로그", group: "npm"),
        ToolCache(path: ".bun/install/cache", title: "Bun 패키지"), ToolCache(path: "Library/Caches/deno", title: "Deno"),
        ToolCache(path: ".gradle/caches", title: "Gradle", group: "Gradle"),
        ToolCache(path: ".gradle/wrapper/dists", title: "Gradle 배포판", kind: .deps, group: "Gradle"),
        ToolCache(path: ".cargo/git/checkouts", title: "Cargo Git 체크아웃", group: "Cargo"), ToolCache(path: ".cargo/registry/src", title: "Cargo 소스", group: "Cargo"),
        ToolCache(path: ".cargo/registry/cache", title: "Cargo 다운로드", group: "Cargo"), ToolCache(path: "Library/Caches/go-build", title: "Go 빌드"),
        ToolCache(path: "Library/Caches/CocoaPods", title: "CocoaPods"), ToolCache(path: "Library/Caches/org.swift.swiftpm", title: "Swift 패키지"),
        ToolCache(path: "Library/Caches/org.carthage.CarthageKit", title: "Carthage"),
        // Read from a connected device again the next time it is plugged in.
        ToolCache(path: "Library/Developer/Xcode/iOS DeviceSupport", title: "iOS 기기 지원 파일", group: "Xcode 기기 지원"),
        ToolCache(path: "Library/Developer/Xcode/watchOS DeviceSupport", title: "watchOS 기기 지원 파일", group: "Xcode 기기 지원"),
        ToolCache(path: "Library/Developer/Xcode/tvOS DeviceSupport", title: "tvOS 기기 지원 파일", group: "Xcode 기기 지원"),
        ToolCache(path: ".nuget/packages", title: "NuGet 패키지", kind: .deps),
        // The virtual environments beside these two are not downloads.
        ToolCache(path: "Library/Caches/pypoetry/cache", title: "Poetry 캐시", group: "Poetry"),
        ToolCache(path: "Library/Caches/pypoetry/artifacts", title: "Poetry 다운로드", group: "Poetry"),
        ToolCache(path: ".cache/pre-commit", title: "pre-commit 환경"),
        ToolCache(path: "Library/Caches/Cypress", title: "Cypress 브라우저", kind: .deps),
        ToolCache(path: ".kube/cache", title: "kubectl 캐시"), ToolCache(path: "Library/Caches/helm", title: "Helm 캐시"),
        ToolCache(path: "Library/Caches/Homebrew", title: "Homebrew 다운로드"), ToolCache(path: "Library/Caches/node-gyp", title: "node-gyp"),
        ToolCache(path: "Library/Caches/typescript", title: "TypeScript"), ToolCache(path: "Library/Caches/dotslash", title: "DotSlash"),
        // Scripts compiled by Kotlin's main.kts runner. The name has dots but is no bundle ID.
        ToolCache(path: "Library/Caches/main.kts.compiled.cache", title: "Kotlin 스크립트"),
        ToolCache(path: "Library/Caches/electron", title: "Electron 다운로드", group: "Electron"), ToolCache(path: "Library/Caches/electron-builder", title: "electron-builder", group: "Electron"),
        ToolCache(path: "Library/Caches/ms-playwright", title: "Playwright 브라우저", kind: .deps),
        ToolCache(path: ".cache/puppeteer", title: "Puppeteer 브라우저", kind: .deps),
        // The folder above these also holds the login token, settings and datasets the user recorded.
        ToolCache(path: ".cache/huggingface/hub", title: "Hugging Face 모델", kind: .deps, group: "Hugging Face"),
        ToolCache(path: ".cache/huggingface/datasets", title: "Hugging Face 데이터셋", kind: .deps, group: "Hugging Face"),
        ToolCache(path: ".cache/huggingface/xet", title: "Hugging Face 전송 캐시", kind: .deps, group: "Hugging Face"),
    ]

    /// What a JetBrains IDE makes or downloads again. Its folder also holds Local History, the only copy of edits never committed:
    /// the list of changes is in `LocalHistory`, and the text they point to in `caches`. So only these are named, one version at a time.
    static let ideCaches = [("index", "색인"), ("full-line", "코드 완성 모델")]
    private var ideRules: [Rule] {
        let root = home.appendingPathComponent("Library/Caches/JetBrains")
        return names(in: root).filter { !$0.hasPrefix(".") }.sorted().flatMap { version in
            Self.ideCaches.map { folder, title in
                Rule(url: root.appendingPathComponent(version + "/" + folder), title: version + " " + title, owner: "개발 도구", kind: .cache, origin: .dev,
                     group: "JetBrains IDE 캐시")
            }
        }
    }

    /// Folders are matched by what a build tool writes in or beside them. A name alone ("build", "dist") is never enough.
    /// `wanted` limits the answer to the given paths: a move checks what was selected, not every project again.
    func devRules(only wanted: Set<String>? = nil) -> [Rule] {
        let rules = Self.toolCaches.map {
            Rule(url: home.appendingPathComponent($0.path), title: $0.title, owner: "개발 도구", kind: $0.kind, origin: .dev, group: $0.group ?? $0.title)
        } + ideRules
        // Tool caches sit at fixed paths, so a selection of only those needs no walk through the projects.
        if let wanted, wanted.isSubset(of: Set(rules.map(\.url.path))) { return rules }
        let library = home.appendingPathComponent("Library")
        let derived = library.appendingPathComponent("Developer/Xcode/DerivedData")
        var found = [Rule]()
        if physical(derived) {
            for entry in (try? fm.contentsOfDirectory(at: derived, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                let url = derived.appendingPathComponent(entry.lastPathComponent)
                guard Stamp(url.path)?.directory == true, !isArchive(url.lastPathComponent),
                      let names = try? fm.contentsOfDirectory(atPath: url.path), !names.contains(where: isArchive) else { continue }
                found.append(Rule(url: url, title: url.lastPathComponent, owner: "Xcode", kind: .build, origin: .dev))
            }
        }
        for root in projectRoots where Stamp(root.path)?.directory == true && physical(root) {
            func add(_ url: URL, _ kind: Kind, _ tool: String) {
                guard url.path != root.path else { return }
                let relative = String(url.path.dropFirst(root.path.count + 1))
                found.append(Rule(url: url, title: relative, owner: tool, kind: kind, origin: .dev,
                                  group: relative.components(separatedBy: "/").count > 1 ? relative.components(separatedBy: "/")[0] : root.lastPathComponent))
            }
            func walk(_ dir: URL, _ depth: Int) {
                guard depth <= 8, let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return }
                let set = Set(entries.map(\.lastPathComponent))
                if isXcodeOutput(set) { add(dir, .build, "Xcode"); return }
                if set.contains(".fingerprint") && set.contains("deps") { add(dir, .build, "Cargo"); return }
                // `python -m venv .` inside a project leaves sources beside the environment.
                if set.contains("pyvenv.cfg"), depth > 0, set.isSubset(of: Self.venvLayout) { add(dir, .deps, "Python"); return }
                let gradle = !set.isDisjoint(with: ["build.gradle", "build.gradle.kts"])
                for entry in entries {
                    guard let info = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                          info.isDirectory == true, info.isSymbolicLink == false else { continue }
                    let name = entry.lastPathComponent
                    let url = dir.appendingPathComponent(name) // Keep the root's spelling; listing may add /private.
                    switch name {
                    case "node_modules":
                        if set.contains("package.json") { add(url, .deps, "Node") }
                        continue
                    case ".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".angular":
                        if set.contains("package.json") { add(url, .build, "Node") }
                        continue
                    case "target" where set.contains("pom.xml"): add(url, .build, "Maven"); continue
                    case "build" where gradle: add(url, .build, "Gradle"); continue
                    case ".gradle" where gradle: add(url, .build, "Gradle"); continue
                    case ".build" where set.contains("Package.swift") && fm.fileExists(atPath: url.appendingPathComponent("workspace-state.json").path):
                        add(url, .build, "Swift"); continue
                    default: break
                    }
                    // Release archives and bundles are deliverables; agents keep worktrees in hidden folders.
                    if ["app", "xcarchive", "framework", "xcodeproj", "xcworkspace"].contains(url.pathExtension) { continue }
                    if name.hasPrefix("."), ![".build", ".venv", ".worktrees", ".claude", ".codex"].contains(name) { continue }
                    // Extensions that apps keep there look like projects once the home folder is added as one.
                    if url.path == library.path { continue }
                    // The agents install themselves there with a package.json and node_modules of their own.
                    if url.path == claude.path || url.path == codex.path { continue }
                    walk(url, depth + 1)
                }
            }
            walk(root, 0)
        }
        // Project folders may overlap, and git runs once per folder: drop repeats and unasked paths before it.
        var seen = Set(rules.map(\.url.path))
        let unique = found.filter { wanted?.contains($0.url.path) != false && seen.insert($0.url.path).inserted }
        return rules + parallelMap(unique) { trackedByGit($0.url) ? nil : $0 }.compactMap { $0 }
    }
    private static let venvLayout: Set<String> = [
        "pyvenv.cfg", "bin", "lib", "lib64", "include", "share", "etc", "man", "Scripts", "Lib", "Include", ".gitignore", ".DS_Store"
    ]
    private func isArchive(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "xcarchive" || ext == "ipa"
    }
    private func isXcodeOutput(_ names: Set<String>) -> Bool {
        names.contains("ModuleCache.noindex")
            && !names.isDisjoint(with: ["Build", "Index.noindex", "Intermediates.noindex", "Products"])
            && !names.contains(where: isArchive)
    }
    private func trackedByGit(_ url: URL) -> Bool {
        // A failed ls-files inside a repository is not proof that the directory is untracked.
        var directory = url
        while true {
            if Stamp(directory.appendingPathComponent(".git").path) != nil {
                guard directory.path != url.path, let result = try? runCommand(URL(fileURLWithPath: "/usr/bin/git"), [
                    "-c", "core.fsmonitor=false", "--literal-pathspecs", "-C", url.deletingLastPathComponent().path,
                    "ls-files", "--", url.lastPathComponent
                ]) else { return true }
                return result.code != 0 || !result.data.isEmpty
            }
            guard errno == ENOENT else { return true }
            if directory.path == "/" { return false }
            directory.deleteLastPathComponent()
        }
    }
}
