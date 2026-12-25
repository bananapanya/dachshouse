import AppKit
import Foundation

struct CaskReview: Identifiable {
    let id = UUID()
    let app: MacApp
    let stamp: Stamp
    let affectedApps: [String]
    let extras: [Candidate]
    /// Scripts that were missing when the command was shown.
    var missing: [String] = []
}

enum CaskRunner {
    static let flags = ["HOMEBREW_NO_AUTO_UPDATE":"1", "HOMEBREW_NO_AUTOREMOVE":"1",
                        "HOMEBREW_NO_INSTALL_CLEANUP":"1", "HOMEBREW_NO_ANALYTICS":"1"]
    static func execute(_ cask: Cask) async throws {
        if cask.attention { try await terminal(cask); return }
        let result = try await Task.detached(priority: .userInitiated) {
            try runCommand(cask.brew, cask.arguments,
                           env: ProcessInfo.processInfo.environment.merging(flags) { _, new in new })
        }.value
        if result.code != 0 {
            throw HouseError(String(decoding: result.data.suffix(3200), as: UTF8.self))
        }
    }
    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func terminalScript(_ cask: Cask) -> String {
        let variables = flags.sorted { $0.key < $1.key }.map { "export " + $0.key + "=" + quoted($0.value) }.joined(separator: "\n")
        return """
        #!/bin/bash
        cd -- "$(dirname "$0")" || exit 1
        umask 077
        echo "$$" > started
        trap 'code=$?; echo "$code" > status.tmp; mv status.tmp status' EXIT
        trap 'exit 130' INT HUP TERM
        \(variables)
        \(([cask.brew.path] + cask.arguments).map(quoted).joined(separator: " "))
        exit $?
        """
    }
    @MainActor private static func terminal(_ cask: Cask) async throws {
        guard let term = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw HouseError("관리자 인증에 사용할 터미널 앱을 찾지 못했습니다.")
        }
        let work = fm.temporaryDirectory.appendingPathComponent("DachsHouse-" + UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let script = work.appendingPathComponent("Homebrew 제거.command")
        try terminalScript(cask).write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        _ = try await NSWorkspace.shared.open([script], withApplicationAt: term, configuration: NSWorkspace.OpenConfiguration())
        let start = Date()
        func finished() throws -> Bool {
            guard let result = try? String(contentsOf: work.appendingPathComponent("status"), encoding: .utf8) else { return false }
            guard result.trimmingCharacters(in: .whitespacesAndNewlines) == "0" else {
                throw HouseError("Homebrew가 제거를 완료하지 못했습니다. 터미널의 결과를 확인하세요.")
            }
            return true
        }
        while true {
            try await Task.sleep(nanoseconds: 900_000_000)
            if try finished() { return }
            if let text = try? String(contentsOf: work.appendingPathComponent("started"), encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                // The script may have written its status and exited since the read above.
                if kill(pid, 0) != 0 && errno == ESRCH {
                    if try finished() { return }
                    throw HouseError("터미널 작업이 종료되었습니다. 다시 검사하세요.")
                }
            } else if Date().timeIntervalSince(start) > 120 {
                throw HouseError("터미널에서 명령이 시작되지 않았습니다.")
            }
        }
    }
}

extension Layout {
    func removeCask(_ plan: CaskReview, permissions: PermissionReset? = nil,
                    execute: (Cask) async throws -> Void = CaskRunner.execute) async throws -> TrashReport {
        let cask = try confirmedCask(for: plan.app, stamp: plan.stamp)
        guard cask.missingScripts == plan.missing else {
            throw HouseError("확인하는 동안 제거 스크립트가 바뀌었습니다. 제거 검토를 다시 여세요.")
        }
        guard let permissions else { return try await finishRemoval(plan, cask, execute) }
        // tccutil needs the app in place, so this has to come before brew.
        let note = clearPermissions(of: plan.app, apps: inventory(), using: permissions)
        do {
            var result = try await finishRemoval(plan, cask, execute)
            result.notes.append(note)
            return result
        } catch { throw HouseError(error.localizedDescription + "\n\n" + note) }
    }
    private func finishRemoval(_ plan: CaskReview, _ cask: Cask, _ execute: (Cask) async throws -> Void) async throws -> TrashReport {
        try await execute(cask)
        if fm.fileExists(atPath: plan.app.id) {
            throw HouseError("Homebrew 명령이 끝났지만 앱 경로에 본체가 남아 있습니다. 재검사 후 설치 상태를 확인하세요.")
        }
        var result = TrashReport()
        guard !plan.extras.isEmpty else { return result }
        let other = inventory()
        guard !other.contains(where: { $0.bundleKey == plan.app.bundleKey && !$0.placement.stray }) else {
            throw HouseError("Homebrew 명령은 끝났지만 앱 사본이 있어 선택한 사용자 파일을 보관했습니다.")
        }
        let rules = appRules(plan.app, apps: other + [plan.app])
        let allowed = Dictionary(uniqueKeysWithValues: rules.filter { $0.kind != .app }.map { ($0.url.path, $0) })
        let folders = plan.extras.filter(\.stamp.directory).map(\.id)
        let held = folders.isEmpty ? [:] : Self.openInside(folders)
        for item in plan.extras {
            guard item.origin == .app(plan.app.id), let rule = allowed[item.id], rule.kind == item.kind else {
                result.failed.append(shortPath(item.url) + " · 소유 관계 재확인 필요"); continue
            }
            if Stamp(item.id) == nil && errno == ENOENT { continue } // May be part of the cask uninstall itself.
            guard rule.currentStamp() == item.stamp else { result.failed.append(shortPath(item.url) + " · 검사 후 변경됨"); continue }
            if let reason = rule.inUse(item.stamp) ?? (item.stamp.directory ? Self.heldReason(item.id, in: held) : nil) {
                result.failed.append(shortPath(item.url) + " · " + reason); continue
            }
            let agent = agentLabel(item.url)
            do { try fm.trashItem(at: item.url, resultingItemURL: nil); result.moved.append(item.id); endMovedAgent(agent, item.url, in: &result) }
            catch { result.failed.append(shortPath(item.url) + " · " + error.localizedDescription) }
        }
        return result
    }
}
