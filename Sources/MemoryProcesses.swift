import AppKit
import Darwin

struct MemoryProcess: Identifiable {
    struct ID: Hashable {
        let pid: pid_t
        let start: UInt64
    }
    let id: ID
    let parent: pid_t
    let name: String
    let bytes: Int64
    let peak: Int64
    let resident: Int64
    var cpuTicks: UInt64 = 0

    static func read(_ pid: pid_t) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(), info.pbi_pid == pid else { return nil }
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0, usage.ri_proc_start_abstime != 0 else { return nil }
        let name = withUnsafeBytes(of: info.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return Self(id: ID(pid: pid, start: usage.ri_proc_start_abstime), parent: Int32(info.pbi_ppid),
                    name: name.isEmpty ? "PID \(pid)" : name,
                    bytes: Int64(clamping: usage.ri_phys_footprint), peak: Int64(clamping: usage.ri_lifetime_max_phys_footprint),
                    resident: Int64(clamping: usage.ri_resident_size),
                    cpuTicks: usage.ri_user_time &+ usage.ri_system_time)
    }

    static func list() -> [Self]? {
        let required = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard required > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(required) / MemoryLayout<pid_t>.stride + 128)
        let returned = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard returned > 0 else { return nil }
        let processes = Set(pids.prefix(Int(returned) / MemoryLayout<pid_t>.stride)).compactMap(read)
        return processes.isEmpty ? nil : processes.sorted { $0.bytes == $1.bytes ? $0.id.pid < $1.id.pid : $0.bytes > $1.bytes }
    }
}

// Counters and elapsed time are both Mach absolute ticks. One busy core is 100%.
struct AppCPU {
    struct Point {
        let date: Date
        let fraction: Double
        let startsSegment: Bool
    }
    private var previous = [MemoryProcess.ID: (owner: MemoryProcess.ID, ticks: UInt64)]()
    private var instant: UInt64?
    private(set) var samples = [MemoryProcess.ID: [Point]]()
    private(set) var current = [MemoryProcess.ID: Double]()
    private static let secondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    mutating func pause() {
        previous.removeAll()
        instant = nil
        current.removeAll()
    }

    mutating func observe(_ groups: [MemoryGroup], at date: Date, instant now: UInt64 = mach_absolute_time()) {
        let elapsed = instant.flatMap { now > $0 ? now - $0 : nil }
        if let elapsed, Double(elapsed) * Self.secondsPerTick < 0.25 { return }
        let valid = elapsed.map { Double($0) * Self.secondsPerTick <= 65 } ?? false
        var next = [MemoryProcess.ID: (owner: MemoryProcess.ID, ticks: UInt64)]()
        var live = [MemoryProcess.ID: [Point]]()
        var measured = [MemoryProcess.ID: Double]()
        for group in groups {
            var work = 0.0
            var rootMatched = false
            for row in group.members {
                next[row.id] = (group.id, row.cpuTicks)
                guard let old = previous[row.id], old.owner == group.id, old.ticks <= row.cpuTicks else { continue }
                work += Double(row.cpuTicks - old.ticks)
                if row.id == group.id { rootMatched = true }
            }
            var history = (samples[group.id] ?? []).filter { (0...300).contains(date.timeIntervalSince($0.date)) }
            if let elapsed, valid, rootMatched {
                let fraction = work / Double(elapsed)
                measured[group.id] = fraction
                history.append(.init(date: date, fraction: fraction, startsSegment: current[group.id] == nil))
            }
            live[group.id] = Array(history.suffix(151))
        }
        previous = next
        current = measured
        instant = now
        samples = live
    }
}

struct MemoryApp: Equatable {
    let pid: pid_t
    let name: String
    let bundle: String
    let url: URL
    let launched: Date?
    let hidden: Bool

    @MainActor static func snapshot(_ app: NSRunningApplication) -> Self? {
        guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier > 1,
              let url = app.bundleURL, let bundle = app.bundleIdentifier, !bundle.isEmpty else { return nil }
        return Self(pid: app.processIdentifier, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                    bundle: bundle, url: url, launched: app.launchDate, hidden: app.isHidden)
    }

    var manageable: Bool {
        pid > 1 && pid != getpid() && launched != nil && !bundle.isEmpty &&
        ![applicationID, "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"]
            .contains(bundle.lowercased())
    }
}

struct MemoryGroup: Identifiable {
    let app: MemoryApp
    let root: MemoryProcess
    let members: [MemoryProcess]
    let bytes: Int64
    var id: MemoryProcess.ID { root.id }

    static func group(_ processes: [MemoryProcess], apps: [MemoryApp]) -> [Self] {
        let byPID = Dictionary(processes.map { ($0.id.pid, $0) }, uniquingKeysWith: { _, new in new })
        let roots = Set(apps.map(\.pid))
        var families = [pid_t: [MemoryProcess]]()
        for process in byPID.values {
            var item = process
            var visited = Set<pid_t>()
            // Stop at the nearest GUI app, even if it was launched by another app.
            while !roots.contains(item.id.pid), visited.insert(item.id.pid).inserted,
                  let parent = byPID[item.parent], parent.id.start <= item.id.start {
                item = parent
            }
            if roots.contains(item.id.pid) { families[item.id.pid, default: []].append(process) }
        }
        return apps.compactMap { app in
            guard let root = byPID[app.pid], let family = families[app.pid] else { return nil }
            return Self(app: app, root: root, members: family.sorted { $0.bytes > $1.bytes },
                        bytes: family.reduce(0) { $0 + $1.bytes })
        }.sorted { $0.bytes == $1.bytes ? $0.id.pid < $1.id.pid : $0.bytes > $1.bytes }
    }

    func canQuit(protected: Set<String>) -> Bool {
        app.manageable && id.pid == app.pid && !protected.contains(app.bundle)
    }

    // An app may quit and relaunch between the review sheet and the user's confirmation.
    func matches(_ current: MemoryApp, process: MemoryProcess.ID, protected: Set<String>) -> Bool {
        canQuit(protected: protected) && current.manageable && id == process && current.pid == app.pid &&
        current.launched == app.launched && current.bundle == app.bundle && current.url == app.url
    }

    @MainActor func runningApp(protected: Set<String>) -> NSRunningApplication? {
        guard let running = NSRunningApplication(processIdentifier: id.pid),
              let current = MemoryApp.snapshot(running), let process = MemoryProcess.read(id.pid),
              matches(current, process: process.id, protected: protected) else { return nil }
        return running
    }
}

struct MemoryBaseline {
    let date: Date
    let processes, apps: [MemoryProcess.ID: Int64]
    private var newApps = [MemoryProcess.ID: (date: Date, bytes: Int64)]()

    init(date: Date, rows: [MemoryProcess], groups: [MemoryGroup]) {
        self.date = date
        processes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.bytes) })
        apps = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.bytes) })
    }

    // A new launch gets its own first sample. Keep only IDs still in this session's list.
    mutating func observe(_ groups: [MemoryGroup], at now: Date) {
        var live = [MemoryProcess.ID: (date: Date, bytes: Int64)]()
        for group in groups where apps[group.id] == nil {
            live[group.id] = newApps[group.id] ?? (now, group.bytes)
        }
        newApps = live
    }

    func change(for group: MemoryGroup) -> (date: Date, bytes: Int64)? {
        if let bytes = apps[group.id] { return (date, group.bytes - bytes) }
        guard let first = newApps[group.id] else { return nil }
        return (first.date, group.bytes - first.bytes)
    }
}

struct MemoryReview: Identifiable {
    let id = UUID()
    let groups: [MemoryGroup]
    let force: Bool

    func request(protected: Set<String>, send: (MemoryGroup, Bool) -> Bool) -> [MemoryGroup] {
        guard !force || groups.count == 1 else { return [] }
        return groups.filter { $0.canQuit(protected: protected) && send($0, force) }
    }
}
