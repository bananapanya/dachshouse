import AppKit
import Foundation
import Security

enum Channel: String, CaseIterable {
    case system = "macOS 기본", store = "App Store", brew = "Homebrew", package = "설치 패키지", external = "외부 배포", unknown = "출처 미확인"
    var icon: String {
        switch self {
        case .system: return "apple.logo"
        case .store: return "app.badge"
        case .brew: return "shippingbox"
        case .package: return "shippingbox.and.arrow.backward"
        case .external: return "arrow.down.circle"
        case .unknown: return "questionmark.circle"
        }
    }
}
struct Cask: Hashable {
    let token: String
    let prefix: URL
    let attention: Bool
    let actions: [String]
    /// Absolute paths of the uninstall scripts recorded when the cask was installed.
    var scripts: [String] = []
    var brew: URL { prefix.appendingPathComponent("bin/brew") }
    /// An app that updates itself can move its scripts while the receipt keeps the old paths. Homebrew runs the steps in order
    /// and stops at a script it cannot find, after earlier ones have already deleted files. The test matches Homebrew's own.
    var missingScripts: [String] { scripts.filter { !fm.fileExists(atPath: $0) } }
    /// `--force` skips the missing scripts. The app itself still goes: a cask is only matched to an app through
    /// its package receipt or its app link, and Homebrew removes both without a script.
    var arguments: [String] { ["uninstall", "--cask"] + (missingScripts.isEmpty ? [] : ["--force"]) + [token] }
    var command: String { ([brew.path] + arguments).joined(separator: " ") }
}
struct InstallSource: Hashable {
    var channel: Channel
    var evidence: String
    var cask: Cask?
    var vendorTool = false
    var manual: Bool { channel == .package || vendorTool && cask == nil }
    var action: String {
        if channel == .system { return "시스템 보호" }
        if channel == .brew { return "Homebrew로 제거" }
        if manual { return "제작사 제거 도구" }
        return "휴지통 이동"
    }
}

struct CaskCatalog {
    var byPath: [String: Cask] = [:]
    var byPackage: [String: Cask] = [:]
    static let standard = [URL(fileURLWithPath: "/opt/homebrew"), URL(fileURLWithPath: "/usr/local")]
    init(prefixes: [URL]) {
        for prefix in prefixes {
            let room = prefix.appendingPathComponent("Caskroom")
            for folder in (try? fm.contentsOfDirectory(at: room, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                let token = folder.lastPathComponent
                guard token.range(of: #"^[a-z0-9][a-z0-9+@._-]*$"#, options: .regularExpression) != nil else { continue }
                let receipt = folder.appendingPathComponent(".metadata/INSTALL_RECEIPT.json")
                guard let bytes = try? Data(contentsOf: receipt),
                      let doc = (try? JSONSerialization.jsonObject(with: bytes)) as? [String:Any] else { continue }
                let artifacts = doc["uninstall_artifacts"] as? [[String: Any]] ?? []
                let uninstall = artifacts.flatMap { $0["uninstall"] as? [[String:Any]] ?? [] }
                let names = Set(uninstall.flatMap(Array.init).map(\.key))
                let cask = Cask(token: token, prefix: prefix,
                                attention: !names.subtracting(["quit", "login_item"]).isEmpty ||
                                    doc["uninstall_flight_blocks"] as? Bool == true,
                                actions: names.sorted(),
                                scripts: uninstall.flatMap { info in
                                    ["early_script", "script"].compactMap {
                                        info[$0] as? String ?? (info[$0] as? [String: Any])?["executable"] as? String
                                    }
                                }.filter { $0.hasPrefix("/") })
                for info in uninstall {
                    let ids = info["pkgutil"] as? [String] ?? (info["pkgutil"] as? String).map { [$0] } ?? []
                    for id in ids { byPackage[id] = cask }
                }
                // The installed cask's staged .app symlink records the actual target, including custom appdir.
                let versions = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for version in versions {
                    guard let e = fm.enumerator(at: version, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles],
                                                errorHandler: { _, _ in true }) else { continue }
                    for case let u as URL in e {
                        // The staged app is a link. Asked at a link or a file, the enumerator skips the folder it reads next.
                        let folder = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                        if u.pathExtension.lowercased() == "app" {
                            if folder { e.skipDescendants() }
                            byPath[u.resolvingSymlinksInPath().path] = cask
                        } else if folder && (e.level >= 3 || u.pathExtension == "pkg") { e.skipDescendants() }
                    }
                }
            }
        }
    }
}
/// Apps opened from Finder have no locale, and command line tools then escape every Korean character in their output.
var utf8Environment: [String: String] {
    ProcessInfo.processInfo.environment.merging(["LC_ALL": "en_US.UTF-8"]) { $1 }
}
struct CommandResult { let code: Int32; let data: Data }
func runCommand(_ executable: URL, _ arguments: [String], env: [String:String]? = nil) throws -> CommandResult {
    let process = Process(), pipe = Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = env
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return CommandResult(code: process.terminationStatus, data: data)
}
func installerIDs(for url: URL) -> [String] {
    guard let result = try? runCommand(URL(fileURLWithPath: "/usr/sbin/pkgutil"),
                                       ["--file-info-plist", url.appendingPathComponent("Contents/Info.plist").path]),
          result.code == 0, let parsed = try? PropertyListSerialization.propertyList(from: result.data, format: nil),
          let document = parsed as? [String:Any], let list = document["path-info"] as? [[String:Any]]
    else { return [] }
    return list.compactMap { $0["pkgid"] as? String }
}
func signer(for url: URL) -> String? {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let certs = (info as NSDictionary?)?[kSecCodeInfoCertificates] as? [SecCertificate],
          let cert = certs.first else { return nil }
    return SecCertificateCopySubjectSummary(cert) as String?
}
func identifySource(_ url: URL, catalog: CaskCatalog, pkg: (URL)->[String] = installerIDs, signing: (URL)->String? = signer) -> InstallSource {
    let actual = url.resolvingSymlinksInPath().path
    // /System/Cryptexes/App is itself a link into the Preboot volume, which is where Safari's path ends.
    if ["/System/Applications/", "/System/Cryptexes/", "/System/Library/", "/System/Volumes/Preboot/Cryptexes/"].contains(where: actual.hasPrefix) {
        return .init(channel: .system, evidence: "시스템 볼륨 · " + actual)
    }
    if let cask = catalog.byPath[actual] {
        return .init(channel: .brew, evidence: "Caskroom 설치 영수증과 앱 경로 일치 · " + cask.token, cask: cask)
    }
    let ids = pkg(url)
    if let cask = ids.compactMap({ catalog.byPackage[$0] }).first {
        return .init(channel: .brew, evidence: "Caskroom 등록 + macOS 패키지 영수증 · " + ids.joined(separator: ", "), cask: cask)
    }
    let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
    if let stamp = Stamp(receipt.path), stamp.regular,
       ((try? receipt.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0 {
        return .init(channel: .store, evidence: "앱 번들에 Mac App Store 영수증이 있음")
    }
    if !ids.isEmpty { return .init(channel: .package, evidence: "macOS 패키지 영수증 · " + ids.joined(separator: ", ")) }
    let uninstaller = ["Contents/MacOS/uninstall", "Contents/Resources/Uninstall.app", "Contents/Resources/Uninstaller.app"]
        .contains { fm.fileExists(atPath: url.appendingPathComponent($0).path) }
    if let subject = signing(url), subject.hasPrefix("Developer ID Application:") {
        return .init(channel: .external, evidence: subject, vendorTool: uninstaller)
    }
    return .init(channel: .unknown, evidence: "설치 출처를 알 수 있는 기록 없음", vendorTool: uninstaller)
}

extension Layout {
    func confirmedCask(for app: MacApp, stamp: Stamp) throws -> Cask {
        let current = inventory()
        guard !app.protected, let old = app.source.cask,
              let live = current.first(where: { $0.id == app.id }), !live.protected,
              live.bundle == app.bundle, Stamp(app.id) == stamp, live.source.cask == old else {
            throw HouseError("설치 정보가 바뀌었습니다. 앱 목록을 다시 검사하세요.")
        }
        let running = Self.runningBundleIDs
        let active = current.filter { $0.source.cask == old && (running.contains($0.bundleKey) || runsInside($0.id)) }
        guard active.isEmpty else { throw HouseError("먼저 종료할 앱 · " + active.map(\.name).joined(separator: ", ")) }
        guard fm.isExecutableFile(atPath: old.brew.path) else { throw HouseError("이 설치를 관리하는 brew 실행 파일을 찾을 수 없습니다.") }
        return old
    }
}
struct HouseError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
