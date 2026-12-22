import Darwin
import Foundation

/// A TCP port some process of this account is waiting on.
struct ListeningPort: Identifiable {
    struct Socket: Hashable {
        let pid: pid_t
        let port: Int
        let command: String
        var exposed: Bool // Reachable from other devices, not only from this Mac.
        var host = "localhost" // Where a browser on this Mac reaches it.
    }
    let socket: Socket
    let process: MemoryProcess.ID
    let path: String?
    let folder: String?
    var id: String { "\(socket.pid):\(socket.port)" }
    var port: Int { socket.port }
    var address: String { "http://\(socket.host):\(port)" }
    var name: String { path.map { ($0 as NSString).lastPathComponent } ?? socket.command }
    /// Apps quit through the memory page, which checks unsaved work. macOS restarts its own services.
    var stoppable: Bool { Self.stoppable(path) }

    static func stoppable(_ path: String?) -> Bool {
        guard let path, path.hasPrefix("/") else { return false }
        // python3 runs from a Python.app inside its framework, and Xcode carries command line tools of its own.
        var location = path[...]
        if let python = location.range(of: "/Resources/Python.app/Contents/MacOS/Python", options: [.anchored, .backwards]) { location = location[..<python.lowerBound] }
        if let tools = location.range(of: ".app/Contents/Developer/") { location = location[tools.upperBound...] }
        guard !location.contains(".app/") else { return false }
        return !["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// lsof -F output: "p" starts a process, "c" names it, and "n" is an address such as "*:3000" or "[::1]:3000".
    static func parse(_ text: String) -> [Socket] {
        var found = [String: Socket](), pid: pid_t?, command = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = pid_t(value); command = ""
            case "c": command = value
            case "n":
                guard let pid, let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]), port > 0 else { continue }
                let host = value[..<colon]
                let exposed = !(host.hasPrefix("127.") || host == "[::1]" || host == "localhost")
                // A server on one network address does not answer on localhost.
                let single = host != "127.0.0.1" && host.contains(".") && host.allSatisfy { $0 == "." || $0.isNumber }
                let key = "\(pid):\(port)"
                if found[key] == nil {
                    found[key] = Socket(pid: pid, port: port, command: command, exposed: exposed, host: single ? String(host) : "localhost")
                } else {
                    if exposed { found[key]?.exposed = true }
                    if !single { found[key]?.host = "localhost" }
                }
            default: continue
            }
        }
        return found.values.sorted { $0.port != $1.port ? $0.port < $1.port : $0.pid < $1.pid }
    }

    /// lsof exits with 1 when nothing matches, so its status cannot tell an empty list from a failure. No output with status 1 means no ports.
    static func sockets() -> [Socket]? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-w", "-a", "-u", String(getuid()), "-iTCP", "-sTCP:LISTEN", "-Fpcn"]
        task.environment = utf8Environment
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = pipe
        do { try task.run() } catch { return nil }
        let deadline = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6, execute: deadline)
        defer { deadline.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationReason == .exit, task.terminationStatus <= 1 else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    static func list() -> [Self]? {
        sockets()?.compactMap { socket in
            guard let process = MemoryProcess.read(socket.pid) else { return nil } // Gone since lsof ran.
            return Self(socket: socket, process: process.id, path: MemoryProcess.path(of: socket.pid), folder: folder(of: socket.pid))
        }
    }

    /// The folder a server was started in tells two "node" rows apart.
    private static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty || path == "/" ? nil : path
    }

    enum StopResult: Equatable { case stopped, changed, refused, stillOpen }
    /// Asks the process to quit after checking it is still the one on screen. Never forces it.
    static func stop(_ row: Self, current: () -> [Self]? = Self.list, signal: (pid_t) -> Bool = { kill($0, SIGTERM) == 0 },
                     wait: () -> Void = { usleep(300_000) }) -> StopResult {
        guard row.stoppable else { return .refused }
        guard let now = current()?.first(where: { $0.id == row.id }), now.process == row.process, now.path == row.path else { return .changed }
        guard signal(row.socket.pid) else { return .refused }
        for _ in 0..<10 {
            wait()
            // Another process on the same port usually means launchd or a watcher started it again.
            if let rows = current(), !rows.contains(where: { $0.port == row.port }) { return .stopped }
        }
        return .stillOpen
    }
}
