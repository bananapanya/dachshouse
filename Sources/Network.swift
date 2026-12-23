import AppKit
import Combine
import Darwin

struct TransferCounters: Equatable {
    let down, up: UInt64
    /// Bits per second the link is rated for. 0 when nothing is connected.
    var speed: UInt64 = 0

    /// Time in which no link can pass 2 GB. With longer intervals the 32-bit counters could have started over unnoticed.
    static func longestInterval(_ links: [String: Self]) -> TimeInterval {
        let fastest = links.values.map(\.speed).max() ?? 0
        return fastest > 0 ? max(1, (0.85 * Double(1 << 31) * 8 / Double(fastest)).rounded(.down)) : .infinity
    }

    static func change(_ links: [String: Self], from previous: [String: Self]) -> (down: Double, up: Double)? {
        guard links.count == previous.count else { return nil }
        var down = 0.0, up = 0.0
        for (name, value) in links {
            guard let old = previous[name], let received = step(value.down, old.down), let sent = step(value.up, old.up) else { return nil }
            down += Double(received)
            up += Double(sent)
        }
        return (down, up)
    }
    /// macOS hands this app 32-bit interface counters, so they start over every 4 GB. A smaller drop is a reset link.
    private static func step(_ new: UInt64, _ old: UInt64) -> UInt64? {
        if new >= old { return new - old }
        guard old <= UInt32.max, old - new > 1 << 31 else { return nil }
        return new + (1 << 32) - old
    }

    static func includes(_ name: String) -> Bool {
        // Count traffic on the underlying link once, excluding loopback, VPN and virtual bridges.
        ["en", "pdp_ip"].contains { prefix in
            let suffix = name.dropFirst(prefix.count)
            return name.hasPrefix(prefix) && !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
        }
    }

    static func read() -> [String: Self]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes in
            var counters = [String: Self]()
            var offset = 0
            while offset + 4 <= length {
                let size = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, offset + size <= length else { return nil }
                defer { offset += size }
                guard bytes[offset + 3] == RTM_IFINFO2, size >= MemoryLayout<if_msghdr2>.size else { continue }
                let info = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard info.ifm_flags & IFF_UP != 0, info.ifm_flags & IFF_RUNNING != 0 else { continue }
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(info.ifm_index), &name) != nil else { continue }
                let key = String(cString: name)
                guard includes(key) else { continue }
                counters[key] = .init(down: info.ifm_data.ifi_ibytes, up: info.ifm_data.ifi_obytes, speed: info.ifm_data.ifi_baudrate)
            }
            return counters
        }
    }
}

struct TransferRate {
    let date: Date
    let down, up: Double
    let startsSegment: Bool

    static func text(_ speed: Double?, compact: Bool = false) -> String {
        guard let speed, speed.isFinite, speed >= 0 else { return "—" }
        let scale: Double = speed >= 1e9 ? 1e9 : speed >= 1e6 ? 1e6 : speed >= 1e3 ? 1e3 : 1
        let unit = scale == 1e9 ? "GB" : scale == 1e6 ? "MB" : scale == 1e3 ? "KB" : "B"
        let value = (speed / scale).formatted(.number.precision(.fractionLength(0...(scale == 1 ? 0 : 1))))
        return value + (compact ? unit : " " + unit + "/s")
    }
}

struct TransferHistory {
    private var last: (time: TimeInterval, links: [String: TransferCounters])?
    private(set) var rate: TransferRate?
    private(set) var samples = [TransferRate]()
    private(set) var received: Double = 0
    private(set) var sent: Double = 0
    private(set) var seconds: TimeInterval = 0

    mutating func resetTotals() {
        received = 0
        sent = 0
        seconds = 0
        pause()
    }

    mutating func pause() {
        last = nil
        rate = nil
    }

    mutating func observe(_ links: [String: TransferCounters]?, time: TimeInterval, date: Date) {
        samples.removeAll { !(0...120).contains(date.timeIntervalSince($0.date)) }
        guard let links, !links.isEmpty else { pause(); return }
        guard let last, (0...12).contains(time - last.time),
              let delta = TransferCounters.change(links, from: last.links) else {
            self.last = (time, links)
            rate = nil
            return
        }
        let elapsed = time - last.time
        guard elapsed >= 0.25 else { return }
        self.last = (time, links)
        let next = TransferRate(date: date, down: delta.down / elapsed, up: delta.up / elapsed,
                                startsSegment: rate == nil)
        received += delta.down
        sent += delta.up
        seconds += elapsed
        samples.append(next)
        rate = next
    }
}

@MainActor final class NetworkMonitor: ObservableObject {
    func resetTotals() {
        history.resetTotals()
        schedule(force: true)
    }
    enum Surface { case page, popup, dashboard, widget, widgetPreview, quality, status }
    @Published private(set) var history = TransferHistory()
    @Published private(set) var interfaces = [String]()
    /// Per-app transfer. Read only while the network page is visible.
    @Published private(set) var apps = AppTraffic()
    private var readingApps = false
    private var appToken = 0
    @Published var showMenu: Bool {
        didSet {
            guard oldValue != showMenu else { return }
            preferences.set(showMenu, forKey: "networkMenu")
            schedule()
        }
    }
    var menuInserted: Bool {
        get { showMenu }
        set { if showMenu != newValue { showMenu = newValue } }
    }
    private var visible = Set<Surface>()
    private let preferences: UserDefaults
    private var timer: Timer?
    private var observers = Set<AnyCancellable>()
    private var sleeping = false
    /// Displays off, or another account in front: nobody can read a menu bar item or a widget.
    private var unseen = Set<String>()
    private var appReadAt: TimeInterval = 0
    private var generation = 0
    private var longestInterval = TimeInterval.infinity

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        showMenu = preferences.bool(forKey: "networkMenu")
    }
    deinit { timer?.invalidate() }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.setSleeping(true)
        }.store(in: &observers)
        workspace.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.setSleeping(false)
        }.store(in: &observers)
        for (name, reason, hidden) in [(NSWorkspace.screensDidSleepNotification, "screens", true), (NSWorkspace.screensDidWakeNotification, "screens", false),
                                       (NSWorkspace.sessionDidResignActiveNotification, "session", true), (NSWorkspace.sessionDidBecomeActiveNotification, "session", false)] {
            workspace.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in self?.setUnseen(reason, hidden) }.store(in: &observers)
        }
        schedule()
    }

    func setUnseen(_ reason: String, _ hidden: Bool) {
        if hidden { unseen.insert(reason) } else { unseen.remove(reason) }
        schedule()
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        history.pause()
        pauseApps()
        schedule(force: true)
    }

    var cadence: TimeInterval? {
        guard !sleeping else { return nil }
        if !visible.isDisjoint(with: [.page, .popup, .dashboard, .quality]) { return min(2, longestInterval) }
        // The page keeps counting with the displays off, so a long transfer left on screen is still added up. Menu bar and widgets wait.
        guard unseen.isEmpty else { return nil }
        return showMenu || !visible.isDisjoint(with: [.widget, .widgetPreview, .status]) ? min(5, longestInterval) : nil
    }

    func display(_ surface: Surface, visible show: Bool) {
        if show { visible.insert(surface) } else { visible.remove(surface) }
        if surface == .page && !show { pauseApps() }
        schedule()
        if surface == .page && show { sampleApps() }
    }

    func resetApps() {
        appToken &+= 1
        apps = AppTraffic()
        sampleApps()
    }

    private func pauseApps() {
        appToken &+= 1 // A reading still under way belongs to the interval that just ended.
        apps.pause()
    }

    private func sampleApps() {
        guard !observers.isEmpty, !sleeping, visible.contains(.page), !readingApps else { return }
        readingApps = true
        appReadAt = ProcessInfo.processInfo.systemUptime
        let token = appToken, running = TrafficOwner.apps()
        Task {
            let (snapshot, owners, time, date) = await Task.detached(priority: .utility) {
                let snapshot = TrafficSnapshot.read()
                let time = ProcessInfo.processInfo.systemUptime, date = Date()
                let owners = (snapshot?.names ?? [:]).reduce(into: [pid_t: TrafficOwner]()) { result, item in
                    result[item.key] = TrafficOwner.find(item.key, name: item.value, apps: running)
                }
                return (snapshot, owners, time, date)
            }.value
            readingApps = false
            guard token == appToken else { sampleApps(); return }
            apps.observe(snapshot, time: time, date: date) { owners[$0] ?? TrafficOwner(id: "pid:\($0)", name: "PID \($0)", url: nil) }
        }
    }

    private func schedule(force: Bool = false) {
        guard !observers.isEmpty, force || timer?.timeInterval != cadence else { return }
        generation &+= 1
        timer?.invalidate()
        timer = nil
        guard let cadence else { history.pause(); interfaces = []; return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: cadence, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sample()
                // A fast link shortens the timer for the interface counters, which wrap. nettop's do not, and each read starts a process.
                if ProcessInfo.processInfo.systemUptime - self.appReadAt >= 1.8 { self.sampleApps() }
            }
        }
        timer?.tolerance = cadence * 0.1
    }

    private func sample() {
        guard cadence != nil else { return }
        generation &+= 1
        let token = generation
        Task {
            let (counters, time, date) = await Task.detached(priority: .utility) {
                (TransferCounters.read(), ProcessInfo.processInfo.systemUptime, Date())
            }.value
            guard token == generation else { return }
            let names = counters?.keys.sorted() ?? []
            if interfaces != names { interfaces = names; longestInterval = .infinity }
            history.observe(counters, time: time, date: date)
            // Only ever shorter. A wireless link changes its speed all the time and must not restart the timer with every reading.
            longestInterval = min(longestInterval, TransferCounters.longestInterval(counters ?? [:]))
            schedule()
        }
    }
}
