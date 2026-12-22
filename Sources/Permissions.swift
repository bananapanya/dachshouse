import AppKit
import CoreServices
import SQLite3

struct Grant: Hashable {
    let service: String
    let client: String
    let isPath: Bool
    /// Only services with a page in System Settings. Others, such as iCloud sync, are macOS bookkeeping.
    static let services: [String: (label: String, pane: String)] = {
        var all: [String: (label: String, pane: String)] = [
            "Accessibility": ("손쉬운 사용", "Accessibility"), "PostEvent": ("손쉬운 사용", "Accessibility"),
            "SystemPolicyAllFiles": ("전체 디스크 접근", "AllFiles"), "ScreenCapture": ("화면 녹화", "ScreenCapture"),
            "AudioCapture": ("화면 녹화", "ScreenCapture"), "ListenEvent": ("입력 모니터링", "ListenEvent"),
            "DeveloperTool": ("개발자 도구", "DevTools"), "SystemPolicyAppBundles": ("앱 관리", "AppBundles"),
            "BluetoothAlways": ("Bluetooth", "Bluetooth"), "Camera": ("카메라", "Camera"), "Microphone": ("마이크", "Microphone"),
            "SpeechRecognition": ("음성 인식", "SpeechRecognition"), "Photos": ("사진", "Photos"), "PhotosAdd": ("사진", "Photos"),
            "AddressBook": ("연락처", "Contacts"), "Calendar": ("캘린더", "Calendars"), "Reminders": ("미리 알림", "Reminders"),
            "MediaLibrary": ("미디어 및 Apple Music", "Media"), "AppleEvents": ("자동화", "Automation")]
        for name in ["DesktopFolder", "DocumentsFolder", "DownloadsFolder", "NetworkVolumes", "RemovableVolumes", "AppData"] {
            all["SystemPolicy" + name] = ("파일 및 폴더", "FilesAndFolders")
        }
        return Dictionary(uniqueKeysWithValues: all.map { ("kTCCService" + $0.key, $0.value) })
    }()
}
struct PrivacyPane: Hashable, Identifiable {
    let label: String
    let pane: String
    var id: String { pane }
}
/// Permissions still recorded for an app that is gone.
struct StalePermission: Identifiable {
    let client: String
    let isPath: Bool
    let panes: [PrivacyPane]
    let caution: String?
    var id: String { client }
    /// Doubtful ones have to be picked one by one.
    var bulk: Bool { !isPath && caution == nil }
}
enum PermissionState {
    case unknown, denied, failed(String), ready([StalePermission], partial: Bool)
    var items: [StalePermission] { if case .ready(let list, _) = self { return list }; return [] }
}
enum PermissionStore {
    enum Failure: Error { case denied, missing, unreadable(String) }
    static func read(_ url: URL) throws -> [Grant] {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw Failure.missing
            case EPERM, EACCES: throw Failure.denied
            default: throw Failure.unreadable(String(cString: strerror(errno)))
            }
        }
        close(fd)
        var db: OpaquePointer?, query: OpaquePointer?
        defer { sqlite3_finalize(query); sqlite3_close(db) }
        func problem() -> Failure { .unreadable(db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite") }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw problem() }
        sqlite3_busy_timeout(db, 2000)
        guard sqlite3_prepare_v2(db, "SELECT service, client, client_type FROM access", -1, &query, nil) == SQLITE_OK else { throw problem() }
        var result = [Grant]()
        var step = sqlite3_step(query)
        while step == SQLITE_ROW {
            if let service = sqlite3_column_text(query, 0), let client = sqlite3_column_text(query, 1) {
                result.append(Grant(service: String(cString: service), client: String(cString: client), isPath: sqlite3_column_int(query, 2) == 1))
            }
            step = sqlite3_step(query)
        }
        guard step == SQLITE_DONE else { throw problem() }
        return result
    }
}

struct PermissionReset {
    var execute: (String) throws -> Void
    static let live = PermissionReset { id in
        guard let arguments = arguments(id) else { throw HouseError("번들 ID 형식을 확인할 수 없습니다: " + id) }
        let result = try runCommand(URL(fileURLWithPath: "/usr/bin/tccutil"), arguments)
        guard result.code == 0 else {
            throw HouseError(String(decoding: result.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    /// Without a bundle ID, tccutil resets every app on the Mac. Refuse anything but a plain one.
    static func arguments(_ id: String) -> [String]? {
        guard id.range(of: #"\A[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+\z"#, options: .regularExpression) != nil, !id.hasPrefix("-"),
              !id.lowercased().hasPrefix("com.apple."), id.lowercased() != applicationID.lowercased() else { return nil }
        return ["reset", "All", id]
    }
    /// tccutil accepts only IDs that macOS can match to an app, so lend a removed app an empty one for a moment.
    static func withStandIn(_ id: String, reset: PermissionReset = .live) throws {
        guard arguments(id) != nil else { throw HouseError("번들 ID 형식을 확인할 수 없습니다: " + id) }
        guard !isInstalled(id) else { throw HouseError("앱이 다시 설치되어 권한을 남겼습니다.") }
        // macOS did not match a stand-in in the temporary folder, so keep it under the home folder.
        let work = DiskHistory.storage.deletingLastPathComponent().appendingPathComponent("StandIn-" + UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        let app = work.appendingPathComponent("StandIn.app"), contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": "StandIn", "CFBundleExecutable": "StandIn", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let binary = contents.appendingPathComponent("MacOS/StandIn")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let status = LSRegisterURL(app as CFURL, true)
        guard status == noErr else { throw HouseError("macOS가 권한 초기화를 준비하지 못했습니다. (\(status))") }
        var attempt = 0
        while true {
            attempt += 1
            do { try reset.execute(id); return }
            catch { if attempt >= 6 { throw error } } // Registration can take a moment to reach tccutil.
            Thread.sleep(forTimeInterval: 1.5)
        }
    }
    static func isInstalled(_ id: String) -> Bool {
        let trash = userHome.path + "/.Trash/"
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).contains {
            fm.fileExists(atPath: $0.path) && !$0.path.hasPrefix(trash)
        }
    }
}
struct PermissionReport {
    var cleared: [String] = []
    var failed: [String] = []
    var state = PermissionState.unknown
}

extension Layout {
    var permissionStores: [URL] {
        let path = "Library/Application Support/com.apple.TCC/TCC.db"
        return [home.appendingPathComponent(path)] + (home == userHome ? [URL(fileURLWithPath: "/" + path)] : [])
    }
    func stalePermissions(apps: [MacApp], onRead: (URL, [Grant]) -> Void = { _, _ in }) -> PermissionState {
        var grants = [Grant](), missing = 0
        for store in permissionStores {
            do {
                let rows = try PermissionStore.read(store)
                onRead(store, rows)
                grants += rows
            }
            catch PermissionStore.Failure.denied { return .denied }
            catch PermissionStore.Failure.missing { missing += 1 }
            catch PermissionStore.Failure.unreadable(let reason) { return .failed(reason) }
            catch { return .failed(error.localizedDescription) }
        }
        if missing == permissionStores.count { return .failed("macOS의 권한 기록을 찾지 못했습니다.") }

        let ids = Set((apps.flatMap { [$0.bundle] + $0.embedded } + NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                       + serviceNames()).map { $0.lowercased() })
        func vendor(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
        let vendors = Set(ids.map(vendor))
        func gone(_ grant: Grant) -> Bool {
            if grant.isPath {
                // A path on a disk that is not connected looks missing too.
                guard grant.client.hasPrefix("/"), !["/System/", "/Volumes/", "/usr/"].contains(where: grant.client.hasPrefix) else { return false }
                var info = stat()
                return lstat(grant.client, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
            }
            let key = grant.client.lowercased()
            return PermissionReset.arguments(grant.client) != nil
                && !ids.contains { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }
                && !PermissionReset.isInstalled(grant.client)
        }
        let known = grants.filter { Grant.services[$0.service] != nil }
        let list = Dictionary(grouping: known, by: \.client).compactMap { client, rows -> StalePermission? in
            guard rows.allSatisfy(gone) else { return nil }
            let isPath = rows.contains(where: \.isPath)
            let panes = Set(rows.compactMap { Grant.services[$0.service] }.map { PrivacyPane(label: $0.label, pane: $0.pane) })
            return StalePermission(client: client, isPath: isPath, panes: panes.sorted { $0.label < $1.label },
                                   caution: !isPath && vendors.contains(vendor(client)) ? "설치된 앱이 쓰는 권한일 수 있음" : nil)
        }
        return .ready(list.sorted { $0.client.localizedStandardCompare($1.client) == .orderedAscending }, partial: missing > 0)
    }
    /// Background services and system extensions hold permissions and data without an app of the same ID.
    func serviceNames() -> [String] {
        func names(_ url: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] }
        let library = URL(fileURLWithPath: "/Library")
        var all = launchAgents().filter { fm.fileExists(atPath: $0.program) }.map(\.label)
        for sub in ["LaunchDaemons", "LaunchAgents", "PrivilegedHelperTools"] { all += names(library.appendingPathComponent(sub)) }
        let extensions = library.appendingPathComponent("SystemExtensions")
        for folder in names(extensions) { all += names(extensions.appendingPathComponent(folder)) }
        return all.map { name in [".plist", ".systemextension"].reduce(name) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 } }
            .filter { $0.contains(".") && !$0.hasPrefix(".") }
    }
    func clearStalePermissions(_ clients: [String], clear: (String) throws -> Void = { try PermissionReset.withStandIn($0) }) -> PermissionReport {
        var report = PermissionReport()
        let apps = inventory()
        var stores = Set<URL>()
        let before = stalePermissions(apps: apps) { url, _ in stores.insert(url) }.items
        var tried = [String](), problems = [String: String]()
        for client in clients {
            guard before.contains(where: { $0.client == client && !$0.isPath }) else {
                report.failed.append(client + "  ·  검사 후 바뀌어 남겼습니다. 다시 검사하세요"); continue
            }
            tried.append(client)
            do { try clear(client) } catch { problems[client] = error.localizedDescription }
        }
        // A client can disappear from the filtered list without losing its grants.
        var remaining = Set<String>()
        report.state = stalePermissions(apps: apps) { url, rows in
            stores.remove(url)
            for row in rows where !row.isPath { remaining.insert(row.client.lowercased()) }
        }
        guard case .ready = report.state, stores.isEmpty else {
            report.failed += tried.map { $0 + "  ·  지워졌는지 확인하지 못했습니다" }
            return report
        }
        for client in tried {
            if remaining.contains(client.lowercased()) {
                report.failed.append(client + "  ·  " + (problems[client] ?? "macOS가 지우지 않았습니다. 시스템 설정에서 직접 지우세요"))
            } else { report.cleared.append(client) }
        }
        return report
    }
    /// Permissions belong to a bundle ID, so any other copy would lose them too.
    func clearPermissions(of app: MacApp, apps: [MacApp], using reset: PermissionReset) -> String {
        guard !app.protected, PermissionReset.arguments(app.bundle) != nil else { return app.name + "의 권한은 초기화할 수 없어 남겼습니다." }
        let same = apps.filter { $0.bundle.lowercased() == app.bundle.lowercased() }
        guard !same.contains(where: { $0.id != app.id }), unlistedCopies(of: app, known: same).isEmpty else {
            return "같은 앱의 사본이 있어 " + app.name + "의 권한은 남겼습니다."
        }
        do { try reset.execute(app.bundle); return app.name + "의 권한을 초기화했습니다." }
        catch { return app.name + "의 권한을 초기화하지 못했습니다. " + error.localizedDescription }
    }
}
