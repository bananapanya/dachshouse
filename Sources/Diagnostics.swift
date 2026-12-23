import Foundation

struct LoadStreak {
    private var since: Date?
    private var last: Date?
    private(set) var sustained = false

    mutating func observe(_ busy: Double?, at now: Date, threshold: Double = 0.85) {
        guard let busy, busy >= threshold else { self = Self(); return }
        if last.map({ !(0...65).contains(now.timeIntervalSince($0)) }) ?? true { since = now }
        last = now
        sustained = since.map { now.timeIntervalSince($0) >= 60 } ?? false
    }
}

struct AppTrace: Identifiable {
    struct Point {
        let date: Date
        let bytes: Int64
    }
    let focus: AppFocus
    let id: MemoryProcess.ID
    private(set) var points: [Point] = []
    private(set) var latest: Point
    private(set) var rising = false
    private var interrupted = false

    init(_ group: MemoryGroup, at date: Date) {
        focus = AppFocus(group)
        id = group.id
        latest = Point(date: date, bytes: group.bytes)
        points = [latest]
    }

    var recentStart: Point { points.first { latest.date.timeIntervalSince($0.date) <= 1800 } ?? latest }
    var recentChange: Int64 { latest.bytes - recentStart.bytes }

    mutating func interrupt() {
        rising = false
        interrupted = true
    }

    mutating func record(bytes: Int64, date: Date, tracked: Bool) {
        let elapsed = date.timeIntervalSince(latest.date)
        if interrupted || !(0...150).contains(elapsed) { points.removeAll(); rising = false }
        interrupted = false
        latest = Point(date: date, bytes: bytes)
        points.removeAll { date.timeIntervalSince($0.date) > (tracked ? 7200 : 1800) }
        if let last = points.last, date.timeIntervalSince(last.date) < 55 { return }
        points.append(latest)
        // Require growth throughout three consecutive five-minute spans, not a single jump.
        let anchors = [900.0, 600, 300, 0].compactMap { age in
            points.last { date.timeIntervalSince($0.date) >= age }
        }
        guard anchors.count == 4, let first = anchors.first,
              date.timeIntervalSince(first.date) <= 1050 else { rising = false; return }
        let delta = bytes - first.bytes
        rising = delta >= max(256 << 20, first.bytes / 5) &&
            zip(anchors, anchors.dropFirst()).allSatisfy { $1.bytes - $0.bytes >= 32 << 20 }
    }
}

struct DiagnosticApp: Identifiable {
    let focus: AppFocus
    let id: MemoryProcess.ID
    let bytes: Int64
    let change: Int64?
    let cpu: Double?

    init(_ group: MemoryGroup, change: Int64?, cpu: Double?) {
        focus = AppFocus(group)
        id = group.id
        bytes = group.bytes
        self.change = change
        self.cpu = cpu
    }
}

struct DiagnosticEvent: Identifiable {
    let id = UUID()
    let date: Date
    let title: String
    let detail: String
    let apps: [DiagnosticApp]
}

struct DiagnosticRun {
    private var start: MemoryPoint?
    private var initial = [MemoryProcess.ID: Int64]()
    private var peakCPU = [MemoryProcess.ID: Double]()
    private var pressure = MemoryPressure.unknown
    private var peakThermal = ProcessInfo.ThermalState.nominal
    private var peakGPU, peakRead, peakWrite: Double?
    private(set) var seconds = 0
    private(set) var samples = 0

    mutating func record(_ sample: MemoryPoint, groups: [MemoryGroup]?, cpu: [MemoryProcess.ID: Double],
                         hardware: HardwareReading? = nil,
                         thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> DiagnosticEvent? {
        if thermal.rawValue > peakThermal.rawValue { peakThermal = thermal }
        func raise(_ peak: inout Double?, _ value: Double?) { if let value { peak = max(peak ?? 0, value) } }
        raise(&peakGPU, hardware?.gpu)
        raise(&peakRead, hardware?.disk?.read)
        raise(&peakWrite, hardware?.disk?.written)
        guard let start else {
            start = sample
            pressure = sample.pressure
            samples = 1
            for group in groups ?? [] { initial[group.id] = group.bytes }
            return nil
        }
        let elapsed = sample.date.timeIntervalSince(start.date)
        guard (0...40).contains(elapsed) else {
            return .init(date: sample.date, title: "진단 중단", detail: "측정이 끊겼습니다. 다시 시작하세요.", apps: [])
        }
        // The first reading may have come from a refresh that did not list processes.
        if initial.isEmpty, let groups { for group in groups { initial[group.id] = group.bytes } }
        seconds = Int(elapsed)
        samples += 1
        if sample.pressure.rawValue > pressure.rawValue { pressure = sample.pressure }
        for (id, load) in cpu { peakCPU[id] = max(peakCPU[id] ?? 0, load) }
        guard elapsed >= 29.8 else { return nil }
        var detail = "최고 압력 \(pressure.label)  ·  최고 발열 \(peakThermal.label)  ·  메모리 \(memoryChangeText(sample.used - start.used))"
        if let a = start.swap, let b = sample.swap { detail += "  ·  스왑 " + memoryChangeText(b - a) }
        let apps = (groups ?? []).map { group in
            DiagnosticApp(group, change: initial[group.id].map { group.bytes - $0 }, cpu: peakCPU[group.id])
        }
        if apps.isEmpty { detail += "  ·  앱 측정 불가" }
        var peaks = [String]()
        if let peakGPU { peaks.append("GPU 최고 " + cpuPercent(peakGPU)) }
        if let peakRead, let peakWrite {
            peaks.append("디스크 최고 읽기 " + TransferRate.text(peakRead) + ", 쓰기 " + TransferRate.text(peakWrite))
        }
        if !peaks.isEmpty { detail += "\n" + peaks.joined(separator: "  ·  ") }
        var leaders = Array(apps.sorted { ($0.change ?? .min) > ($1.change ?? .min) }.prefix(3))
        for app in apps.sorted(by: { ($0.cpu ?? -1) > ($1.cpu ?? -1) }).prefix(2)
            where !leaders.contains(where: { $0.id == app.id }) { leaders.append(app) }
        return .init(date: sample.date, title: "진단 결과 · \(Int(elapsed.rounded()))초 · \(samples)회 측정", detail: detail, apps: leaders)
    }
}

// Session only. Never encode process identities, CPU samples or paths into activity history.
struct Diagnostics {
    private(set) var traces = [MemoryProcess.ID: AppTrace]()
    private(set) var tracked = Set<MemoryProcess.ID>()
    private(set) var events = [DiagnosticEvent]()
    private(set) var load = LoadStreak()
    private(set) var run: DiagnosticRun?
    private var lastPressure = MemoryPressure.unknown
    private var lastCapture: Date?
    private var swaps = [(date: Date, bytes: Int64)]()
    private var lastGrowthAlert = [MemoryProcess.ID: Date]()
    private var appLoads = [MemoryProcess.ID: LoadStreak]()

    var rising: [AppTrace] { traces.values.filter(\.rising).sorted { $0.recentChange > $1.recentChange } }
    var watching: [AppTrace] { tracked.compactMap { traces[$0] }.sorted { $0.focus.name < $1.focus.name } }
    var recentGrowth: [AppTrace] {
        traces.values.filter { $0.recentChange > 0 && $0.points.count > 1 }
            .sorted { $0.recentChange > $1.recentChange }
    }

    mutating func toggle(_ group: MemoryGroup, date: Date = Date()) {
        if tracked.remove(group.id) == nil {
            tracked.insert(group.id)
            if traces[group.id] == nil { traces[group.id] = AppTrace(group, at: date) }
        }
    }
    mutating func stop(_ id: MemoryProcess.ID) { tracked.remove(id) }
    mutating func start() { run = DiagnosticRun() }
    mutating func cancel() { run = nil }
    mutating func clear() { events.removeAll() }
    mutating func resetLoad() { load = LoadStreak() }
    mutating func pauseApps() { appLoads.removeAll() }
    mutating func interrupt() {
        traces = traces.filter { tracked.contains($0.key) }
        for id in tracked { traces[id]?.interrupt() }
        pauseApps()
        load = LoadStreak()
        swaps.removeAll()
        run = nil
    }

    func shouldCapture(_ sample: MemoryPoint) -> Bool {
        guard sample.pressure == .warning || sample.pressure == .critical,
              sample.pressure.rawValue > lastPressure.rawValue else { return false }
        return sample.pressure == .critical || lastCapture.map { sample.date.timeIntervalSince($0) >= 60 } ?? true
    }

    mutating func add(_ event: DiagnosticEvent) {
        events.insert(event, at: 0)
        events = Array(events.prefix(32))
    }

    mutating func observe(_ sample: MemoryPoint, groups: [MemoryGroup]?, allApps: Bool,
                          cpu: [MemoryProcess.ID: Double], busy: Double?, hardware: HardwareReading? = nil) -> [String] {
        let date = sample.date
        let capture = shouldCapture(sample)
        if sample.pressure != .unknown { lastPressure = sample.pressure }
        let wasBusy = load.sustained
        load.observe(busy, at: date)
        events.removeAll { !(0...86400).contains(date.timeIntervalSince($0.date)) }
        let rows = groups ?? []
        if capture {
            lastCapture = date
            let apps = rows.prefix(4).map { DiagnosticApp($0, change: nil, cpu: cpu[$0.id]) }
            add(.init(date: date, title: "메모리 압력 " + sample.pressure.label,
                      detail: "사용 중 " + memoryText(sample.used) + "  ·  스왑 " + memoryText(sample.swap) +
                        (apps.isEmpty ? "  ·  앱 측정 불가" : "  ·  당시 메모리 상위 앱"), apps: apps))
        }
        if load.sustained && !wasBusy {
            let top = rows.filter { cpu[$0.id] != nil }.sorted { (cpu[$0.id] ?? 0) > (cpu[$1.id] ?? 0) }.prefix(3)
            add(.init(date: date, title: "전체 CPU 부하 지속", detail: "1분 이상 연속 측정에서 사용률 85% 이상",
                      apps: top.map { DiagnosticApp($0, change: nil, cpu: cpu[$0.id]) }))
        }
        // Compare with the lowest of the last ten minutes. The last reading alone would hide a steady rise between frequent samples.
        if let to = sample.swap {
            swaps.removeAll { !(0...600).contains(date.timeIntervalSince($0.date)) }
            if let low = swaps.reversed().min(by: { $0.bytes < $1.bytes }), to - low.bytes >= 512 << 20 {
                add(.init(date: date, title: "스왑 빠르게 증가",
                          detail: dayTime(low.date) + " 이후 " + memoryChangeText(to - low.bytes), apps: []))
                swaps.removeAll()
            }
            swaps.append((date, to))
        }
        if let report = run?.record(sample, groups: groups, cpu: cpu, hardware: hardware) { add(report); run = nil }
        guard groups != nil else { return [] }
        let live = Set(rows.map(\.id))
        appLoads = appLoads.filter { cpu[$0.key] != nil }
        for group in rows where cpu[group.id] != nil {
            var streak = appLoads[group.id] ?? LoadStreak()
            let wasHigh = streak.sustained
            streak.observe(cpu[group.id], at: date, threshold: 1)
            appLoads[group.id] = streak
            if streak.sustained && !wasHigh {
                add(.init(date: date, title: group.app.name + " CPU 부하 지속",
                          detail: "1분 이상 연속 측정에서 코어 한 개 분량 이상 사용",
                          apps: [DiagnosticApp(group, change: nil, cpu: cpu[group.id])]))
            }
        }
        tracked.formIntersection(live)
        traces = traces.filter { live.contains($0.key) }
        lastGrowthAlert = lastGrowthAlert.filter { live.contains($0.key) }
        var names = [String]()
        for group in rows where allApps || tracked.contains(group.id) {
            var trace = traces[group.id] ?? AppTrace(group, at: date)
            let wasRising = trace.rising
            trace.record(bytes: group.bytes, date: date, tracked: tracked.contains(group.id))
            traces[group.id] = trace
            guard trace.rising && !wasRising,
                  lastGrowthAlert[group.id].map({ date.timeIntervalSince($0) >= 1800 }) ?? true else { continue }
            lastGrowthAlert[group.id] = date
            if tracked.contains(group.id) { names.append(group.app.name) }
            add(.init(date: date, title: group.app.name + " 메모리 증가 지속",
                      detail: "15분 이상 세 구간에서 연속 증가 · 메모리 누수인지는 따로 확인 필요",
                      apps: [DiagnosticApp(group, change: trace.recentChange, cpu: cpu[group.id])]))
        }
        return names
    }
}
