import AppKit
import Darwin

/// Bytes on one open connection. The addresses are hashed while parsing and never kept.
struct FlowBytes: Equatable {
    let pid: pid_t
    let down, up: UInt64
}

struct TrafficSnapshot {
    var flows = [Int: FlowBytes]()
    var names = [pid_t: String]()

    /// nettop's CSV: a "name.pid" row, then one row per open connection of that process.
    static func parse(_ text: String) -> Self {
        var result = Self(), pid: pid_t?
        for line in text.split(whereSeparator: \.isNewline) {
            var fields = line.split(separator: ",", omittingEmptySubsequences: false)
            if fields.last?.isEmpty == true { fields.removeLast() }
            guard fields.count >= 3, let up = UInt64(fields[fields.count - 1]), let down = UInt64(fields[fields.count - 2]) else { continue }
            let label = fields.dropLast(2).joined(separator: ",")
            if label.contains("<->") {
                guard let pid else { continue }
                var hasher = Hasher()
                hasher.combine(pid)
                hasher.combine(label)
                let key = hasher.finalize()
                // Listening sockets can share one label. Add them up instead of losing one.
                let same = result.flows[key]
                result.flows[key] = FlowBytes(pid: pid, down: down &+ (same?.down ?? 0), up: up &+ (same?.up ?? 0))
            } else if let dot = label.lastIndex(of: "."), let id = pid_t(label[label.index(after: dot)...]) {
                pid = id
                result.names[id] = String(label[..<dot])
            } else { pid = nil }
        }
        return result
    }

    /// `-n` skips host name lookups. Without it nettop queries DNS and takes five seconds.
    static func read() -> Self? {
        CareProbe.run("/usr/bin/nettop", ["-n", "-x", "-L", "1", "-t", "external", "-J", "bytes_in,bytes_out"], timeout: 4)
            .map { parse(String(decoding: $0, as: UTF8.self)) }
    }
}

struct TrafficOwner: Hashable {
    let id: String
    let name: String
    let url: URL?
    var bundle = ""
    var focus: AppFocus? { url.flatMap { bundle.isEmpty ? nil : AppFocus(name: name, bundle: bundle, url: $0) } }

    /// The app a process belongs to, or the process itself. Works for processes of other users too.
    static func find(_ pid: pid_t, name: String, apps: [pid_t: Self]) -> Self {
        var current = pid, visited = Set<pid_t>()
        while current > 1, visited.insert(current).inserted {
            if let app = apps[current] { return app }
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(current, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { break }
            current = pid_t(info.pbsi_ppid)
        }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let full = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? (String(cString: buffer) as NSString).lastPathComponent : name
        return Self(id: "process:" + full, name: full, url: nil)
    }

    @MainActor static func apps() -> [pid_t: Self] {
        Dictionary(NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier > 1, let url = app.bundleURL else { return nil }
            return (app.processIdentifier, Self(id: url.path, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url,
                                                bundle: app.bundleIdentifier ?? ""))
        }, uniquingKeysWith: { first, _ in first })
    }
}

/// Transfer per app while the network page is open. Totals only cover open connections, so a closed one must not count backwards.
struct AppTraffic {
    struct Row: Identifiable {
        let owner: TrafficOwner
        var down = 0.0, up = 0.0             // Bytes per second in the last interval
        var received: Double = 0, sent: Double = 0
        var id: String { owner.id }
        var total: Double { received + sent }
    }
    private var last: (time: TimeInterval, flows: [Int: FlowBytes])?
    private var totals = [String: Row]()
    private(set) var since: Date?
    private(set) var failed = false

    /// Largest transfer first, so rows do not jump around with every reading.
    var rows: [Row] {
        totals.values.filter { $0.total > 0 }.sorted { $0.total != $1.total ? $0.total > $1.total : $0.id < $1.id }
    }

    mutating func observe(_ snapshot: TrafficSnapshot?, time: TimeInterval, date: Date, owner: (pid_t) -> TrafficOwner) {
        guard let snapshot else { failed = true; pause(); return }
        failed = false
        defer { last = (time, snapshot.flows) }
        for id in totals.keys { totals[id]?.down = 0; totals[id]?.up = 0 }
        guard let last, time > last.time, time - last.time <= 30 else {
            if since == nil { since = date }
            return
        }
        let elapsed = time - last.time
        var changes = [pid_t: (down: UInt64, up: UInt64)]()
        for (key, flow) in snapshot.flows {
            // A connection opened since the last reading moved all of its bytes in between.
            let old = last.flows[key]
            let down = flow.down >= (old?.down ?? 0) ? flow.down - (old?.down ?? 0) : 0
            let up = flow.up >= (old?.up ?? 0) ? flow.up - (old?.up ?? 0) : 0
            if down > 0 || up > 0 {
                changes[flow.pid, default: (0, 0)].down += down
                changes[flow.pid, default: (0, 0)].up += up
            }
        }
        for (pid, change) in changes {
            let owner = owner(pid)
            var row = totals[owner.id] ?? Row(owner: owner)
            row.down += Double(change.down) / elapsed
            row.up += Double(change.up) / elapsed
            row.received += Double(change.down)
            row.sent += Double(change.up)
            totals[owner.id] = row
        }
    }

    mutating func pause() {
        last = nil
        for id in totals.keys { totals[id]?.down = 0; totals[id]?.up = 0 }
    }
}
