import AppKit
import Combine
import Darwin

struct TransferCounters: Equatable {
    let down, up: UInt64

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
                counters[key] = .init(down: info.ifm_data.ifi_ibytes, up: info.ifm_data.ifi_obytes)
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

    mutating func pause() {
        last = nil
        rate = nil
    }

    mutating func observe(_ links: [String: TransferCounters]?, time: TimeInterval, date: Date) {
        samples.removeAll { !(0...120).contains(date.timeIntervalSince($0.date)) }
        guard let links, !links.isEmpty else { pause(); return }
        if let last, links.keys == last.links.keys, (0..<0.25).contains(time - last.time) { return }
        defer { last = (time, links) }
        let startsSegment = rate == nil
        rate = nil
        guard let last, (0.25...12).contains(time - last.time), links.keys == last.links.keys else { return }
        var down = 0.0, up = 0.0
        for (name, value) in links {
            guard let old = last.links[name], value.down >= old.down, value.up >= old.up else { return }
            down += Double(value.down - old.down)
            up += Double(value.up - old.up)
        }
        let next = TransferRate(date: date, down: down / (time - last.time), up: up / (time - last.time),
                                startsSegment: startsSegment)
        samples.append(next)
        rate = next
    }
}

@MainActor final class NetworkMonitor: ObservableObject {
    enum Surface { case page, popup, dashboard, widget }
    @Published private(set) var history = TransferHistory()
    @Published private(set) var interfaces = [String]()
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
    private var wake: AnyCancellable?
    private var generation = 0

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        showMenu = preferences.bool(forKey: "networkMenu")
    }
    deinit { timer?.invalidate() }

    func start() {
        guard wake == nil else { return }
        wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                self?.history.pause()
                self?.schedule(force: true)
            }
        schedule()
    }

    var cadence: TimeInterval? {
        if !visible.isDisjoint(with: [.page, .popup, .dashboard]) { return 2 }
        return showMenu || visible.contains(.widget) ? 5 : nil
    }

    func display(_ surface: Surface, visible show: Bool) {
        if show { visible.insert(surface) } else { visible.remove(surface) }
        schedule()
    }

    private func schedule(force: Bool = false) {
        guard wake != nil, force || timer?.timeInterval != cadence else { return }
        generation &+= 1
        timer?.invalidate()
        timer = nil
        guard let cadence else { history.pause(); interfaces = []; return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: cadence, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer?.tolerance = cadence * 0.1
    }

    private func sample() {
        guard cadence != nil else { return }
        let token = generation
        Task {
            let counters = await Task.detached(priority: .utility) { TransferCounters.read() }.value
            guard token == generation else { return }
            let names = counters?.keys.sorted() ?? []
            if interfaces != names { interfaces = names }
            history.observe(counters, time: ProcessInfo.processInfo.systemUptime, date: Date())
        }
    }
}
