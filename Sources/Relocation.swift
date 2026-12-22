import AppKit
import Darwin

/// Run from a disk image or Downloads, the app cannot update itself, and dragging another copy into Applications
/// leaves two. Offers to put this copy in Applications in place of an older one, and opens it from there.
struct Relocation {
    let running: URL      // Where this process runs; Gatekeeper may have moved it to a random read-only path
    let original: URL     // Where the person put it
    let destination: URL
    let home: URL

    static let declinedKey = "skipMoveToApplications"

    init(running: URL, original: URL? = nil, home: URL = userHome, applications: URL? = nil) {
        self.running = running
        self.original = original ?? running
        self.home = home
        let system = URL(fileURLWithPath: "/Applications")
        let folder = applications ?? (fm.isWritableFile(atPath: system.path) ? system : home.appendingPathComponent("Applications"))
        // Finder names a second download "DachsHouse 2.app". Under that name it would end up beside the installed app.
        destination = folder.appendingPathComponent("DachsHouse.app")
    }
    var needed: Bool {
        let folders = ["/Applications/", home.path + "/Applications/"]
        return !folders.contains { original.path.hasPrefix($0) } && original.path != destination.path
    }
    /// A copy on a disk image stays there; one the person unpacked goes to the Trash once the new one is in place.
    var leavesOriginal: Bool {
        var info = statfs()
        return statfs(original.path, &info) != 0 || info.f_flags & UInt32(MNT_RDONLY) != 0
    }
    var volume: URL? {
        guard leavesOriginal, original.path.hasPrefix("/Volumes/") else { return nil }
        return URL(fileURLWithPath: "/Volumes/" + original.path.split(separator: "/")[1])
    }
    private struct Release: Equatable {
        let bundle: String
        let build: Int
        let version: String
    }
    private static func release(_ app: URL) -> Release? {
        // Not Bundle: it caches a path's Info.plist, so a replaced copy would still report the old number.
        let url = app.appendingPathComponent("Contents/Info.plist")
        guard Stamp(app.path)?.directory == true, physical(url), Stamp(url.path)?.regular == true,
              let info = NSDictionary(contentsOf: url), info["CFBundlePackageType"] as? String == "APPL",
              let bundle = info["CFBundleIdentifier"] as? String, !bundle.isEmpty,
              let version = info["CFBundleVersion"] as? String, let build = Int(version) else { return nil }
        return Release(bundle: bundle, build: build, version: info["CFBundleShortVersionString"] as? String ?? version)
    }
    static func buildNumber(_ app: URL) -> Int? { release(app)?.build }
    /// The copy in Applications is this version or newer, so open it instead of replacing it.
    var installedIsCurrent: Bool {
        guard let mine = Self.release(running), let theirs = Self.release(destination) else { return false }
        return mine.bundle == theirs.bundle && theirs.build >= mine.build
    }

    /// Finish copying on the target volume before asking an older installation to quit.
    func perform(trash: (URL) throws -> Void = { try fm.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let parent = destination.deletingLastPathComponent()
        let prior = Stamp(destination.path), unpacked = Stamp(original.path), installed = Self.release(destination)
        guard needed, let mine = Self.release(running) else { throw HouseError("옮길 앱의 정보를 확인할 수 없습니다.") }
        func checkDestination() throws {
            guard Stamp(destination.path) == prior else { throw HouseError("설치 위치의 파일이 바뀌었습니다. 다시 시도하세요.") }
            if prior != nil {
                guard let other = Self.release(destination), other.bundle == mine.bundle, other.build < mine.build else {
                    throw HouseError("같은 이름의 파일이나 최신 앱이 있어 기존 항목을 그대로 두었습니다.")
                }
            }
        }
        try checkDestination()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        guard physical(parent) else { throw HouseError("응용 프로그램 폴더가 링크로 연결되어 있습니다.") }
        let work = parent.appendingPathComponent(".DachsHouse-" + UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keepWork = false
        defer { if !keepWork { try? fm.removeItem(at: work) } }
        let staged = work.appendingPathComponent(destination.lastPathComponent)
        let copy = try runCommand(URL(fileURLWithPath: "/usr/bin/ditto"), [running.path, staged.path])
        guard copy.code == 0, Self.release(staged) == mine else {
            throw HouseError("응용 프로그램 폴더에 복사하지 못했습니다. " + String(decoding: copy.data, as: UTF8.self))
        }
        try checkDestination()
        if prior != nil {
            for app in NSWorkspace.shared.runningApplications
            where app.bundleURL?.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path {
                app.terminate()
                for _ in 0..<50 where !app.isTerminated { usleep(100_000) }
                guard app.isTerminated else { throw HouseError("응용 프로그램 폴더의 DachsHouse가 종료되지 않았습니다. 그 앱을 끄고 다시 시도하세요.") }
            }
            try checkDestination()
            // Swap before trashing, so a failed rename can put the installed copy back.
            let retired = work.appendingPathComponent("DachsHouse " + (installed?.version ?? "이전 버전") + ".app") // Its name in the Trash
            try renameExclusive(destination, retired)
            do { try renameExclusive(staged, destination) } catch {
                // If it cannot go back, it stays in the work folder. Removing that would delete it for good.
                do { try renameExclusive(retired, destination) } catch { keepWork = true }
                throw error
            }
            do { try trash(retired) } catch { keepWork = true }
        } else {
            try renameExclusive(staged, destination)
        }
        // The copy keeps the download's quarantine mark, and Gatekeeper would move it to a random path again.
        // The app is notarized, so the mark adds no check.
        _ = try? runCommand(URL(fileURLWithPath: "/usr/bin/xattr"), ["-dr", "com.apple.quarantine", destination.path])
        if let unpacked, !leavesOriginal, Stamp(original.path) == unpacked, Self.release(original) == mine {
            try? trash(original)
        }
    }

    /// The path the person opened when Gatekeeper runs the app from a randomized copy (App Translocation).
    static func originalPath(of url: URL) -> URL? {
        guard url.path.contains("/AppTranslocation/"),
              let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        typealias Lookup = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        return unsafeBitCast(symbol, to: Lookup.self)(url as CFURL, nil)?.takeRetainedValue() as URL?
    }

    @MainActor private static var offered = false
    /// Asks once per launch in a published build. A source build in build/ is where it is on purpose.
    @MainActor static func offer(defaults: UserDefaults = .standard) {
        #if canImport(Sparkle)
        guard !offered else { return } // Reopening the window comes here again.
        offered = true
        let running = Bundle.main.bundleURL
        let translocated = running.path.contains("/AppTranslocation/")
        let original = originalPath(of: running)
        // Without the original path the unpacked copy would stay behind as a second one; leave things as they are.
        guard !translocated || original != nil, !defaults.bool(forKey: declinedKey) else { return }
        let plan = Relocation(running: running, original: original)
        guard plan.needed else { return }
        let alert = NSAlert()
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "다시 묻지 않기"
        if plan.installedIsCurrent {
            alert.messageText = "응용 프로그램 폴더의 DachsHouse를 열까요?"
            alert.informativeText = "이미 같은 버전이나 더 새로운 버전이 설치되어 있습니다. 설치된 앱을 열고 이 사본은 닫습니다."
            alert.addButton(withTitle: "설치된 앱 열기")
            alert.addButton(withTitle: "그대로 쓰기")
            let answer = alert.runModal()
            if alert.suppressionButton?.state == .on { defaults.set(true, forKey: declinedKey) }
            guard answer == .alertFirstButtonReturn, plan.installedIsCurrent else { return }
            relaunch(plan)
            return
        }
        alert.messageText = "응용 프로그램 폴더로 옮길까요?"
        var detail = "지금은 " + shortPath(plan.original.deletingLastPathComponent()) + "에서 실행 중입니다. "
            + "응용 프로그램 폴더에 두어야 업데이트를 받을 수 있고, 같은 앱이 두 개 생기지 않습니다."
        if fm.fileExists(atPath: plan.destination.path) { detail += "\n\n설치되어 있던 이전 버전은 휴지통으로 옮깁니다." }
        if !plan.leavesOriginal { detail += "\n\n여기 있는 사본은 옮긴 뒤 휴지통으로 갑니다." }
        alert.informativeText = detail
        alert.addButton(withTitle: "옮기기")
        alert.addButton(withTitle: "그대로 쓰기")
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on { defaults.set(true, forKey: declinedKey) }
        guard answer == .alertFirstButtonReturn else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try plan.perform() }.value
                relaunch(plan)
            } catch {
                let failure = NSAlert()
                failure.messageText = "옮기지 못했습니다"
                failure.informativeText = error.localizedDescription
                failure.runModal()
            }
        }
        #endif
    }

    /// Opens the installed copy once this process has quit, then ejects the disk image it came from.
    @MainActor private static func relaunch(_ plan: Relocation) {
        let script = #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; [ -n "$3" ] && /usr/bin/hdiutil detach "$3" -quiet; /usr/bin/open "$2""#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "relaunch", String(getpid()), plan.destination.path, plan.volume?.path ?? ""]
        guard (try? process.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
