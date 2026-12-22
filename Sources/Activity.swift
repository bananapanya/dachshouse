import Foundation

extension ProcessInfo.ThermalState {
    var label: String {
        switch self {
        case .nominal: return "정상"
        case .fair: return "약간 높음"
        case .serious: return "높음"
        case .critical: return "위험"
        @unknown default: return "확인 불가"
        }
    }
}

// Only system measurements and counts belong in persistent events.
struct HouseEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case trash, empty, sort, autoSort, undo, uninstall, sleep, thermal, awake
    }
    let kind: Kind
    let date: Date
    var count: Int?
    var bytes: Int64?
    var start: Date?
    var before: Int?
    var after: Int?
    var thermalState: Int?
    var systemCPU: Int?
    var reason: String?

    static func retained(_ values: [Self], now: Date) -> [Self] {
        Array(values.filter { (0...86400).contains(now.timeIntervalSince($0.date)) }.suffix(512))
    }

    static func trashed(_ moved: [String], items: [Candidate], now: Date = Date()) -> Self? {
        let paths = Set(moved)
        guard !paths.isEmpty else { return nil }
        let confirmed = items.filter { paths.contains($0.id) }
        let complete = confirmed.count == paths.count && !confirmed.contains { $0.size.partial }
        return .init(kind: .trash, date: now, count: paths.count,
                     bytes: complete ? confirmed.reduce(0) { $0 + $1.size.bytes } : nil)
    }

    var row: ActivityRow {
        let number = "\(count ?? 0)개"
        switch kind {
        case .trash:
            return .init(date, .cleanup, "휴지통으로 이동", number + (bytes.map { " · 검사 당시 " + diskText($0) } ?? ""), .trash)
        case .empty:
            return .init(date, .cleanup, "휴지통 비움", bytes.map { "실측 여유 공간 " + changeText($0) } ?? "공간 변화 확인 불가", .trash)
        case .sort, .autoSort:
            return .init(date, .cleanup, kind == .autoSort ? "폴더 자동 분류" : "폴더 정리", number + " 이동", .tidy)
        case .undo:
            return .init(date, .cleanup, "폴더 정리 되돌리기", number + " 복원", .tidy)
        case .uninstall:
            return .init(date, .cleanup, "Homebrew 앱 제거", "추가로 휴지통에 " + number + " 이동", .overview)
        case .sleep:
            let span = start.map { $0.formatted(.dateTime.hour().minute()) + "부터 잠자기" } ?? "잠자기"
            let levels = before.flatMap { b in after.map { "\(b)% → \($0)%" } }
            return .init(date, .sleep, "잠자기에서 복귀", span + (levels.map { " · 배터리 " + $0 } ?? ""), .background)
        case .thermal:
            let level = thermalState.flatMap(ProcessInfo.ThermalState.init(rawValue:))
            let title = level == .nominal ? "발열 정상 복귀" : "발열 " + (level?.label ?? "확인 불가")
            let detail = systemCPU.map { "직전 30초 안에 측정한 전체 CPU \($0)%" } ?? "직전 30초 내 전체 CPU 기록 없음"
            return .init(date, .thermal, title, detail, .diagnosis)
        case .awake:
            let span = start.map { $0.formatted(.dateTime.hour().minute()) + "부터 켜 둠" } ?? "시작 시각 확인 불가"
            return .init(date, .sleep, reason.flatMap(AwakeEnd.init(rawValue:))?.title ?? "잠자기 방지 해제", span, .background)
        }
    }
}

struct ActivityRow: Identifiable {
    enum Scope {
        case latest
        case history(hours: Int, category: Category?)
    }
    enum Category: String, CaseIterable {
        case memory = "메모리", thermal = "발열", power = "전원", disk = "저장 공간", cleanup = "정리", sleep = "잠자기", report = "오류"
        var symbol: String {
            switch self {
            case .memory: return "memorychip"
            case .thermal: return "thermometer.medium"
            case .power: return "bolt.fill"
            case .disk: return "internaldrive"
            case .cleanup: return "trash"
            case .sleep: return "moon.zzz.fill"
            case .report: return "exclamationmark.triangle"
            }
        }
    }
    let date: Date
    let category: Category
    let title: String
    let detail: String
    let destination: Page
    var id: String { "\(date.timeIntervalSinceReferenceDate)-\(category.rawValue)-\(title)" }

    init(_ date: Date, _ category: Category, _ title: String, _ detail: String, _ destination: Page) {
        self.date = date
        self.category = category
        self.title = title
        self.detail = detail
        self.destination = destination
    }

    static func timeline(memory: [MemoryPoint], power: [BatteryPoint], disk: [VolumePoint],
                         events: [HouseEvent], reports: [MacReport] = [], now: Date = Date(), scope: Scope = .history(hours: 24, category: nil)) -> [Self] {
        let category: Category?
        let start: Date
        switch scope {
        case .latest:
            category = nil
            start = now.addingTimeInterval(-86400)
        case let .history(hours, filter):
            category = filter
            start = now.addingTimeInterval(-3600 * Double(min(24, max(1, hours))))
        }
        let recent = HouseEvent.retained(events, now: now)
        var rows = [Self]()
        // The dashboard refreshes every few seconds. Format only the newest candidate from each source.
        func wanted(_ date: Date) -> Bool {
            guard date >= start && date <= now else { return false }
            if case .latest = scope, let latest = rows.last { return date > latest.date }
            return true
        }
        for event in recent.reversed() where wanted(event.date) {
            let row = event.row
            if category == nil || category == row.category { rows.append(row) }
        }
        let wakes = recent.filter { $0.kind == .sleep }.map(\.date)
        func continuous(_ from: Date, _ to: Date, _ limit: Double) -> Bool {
            (0..<limit).contains(to.timeIntervalSince(from)) && !wakes.contains { $0 > from && $0 <= to }
        }
        if category == nil || category == .memory {
            for i in memory.indices.reversed() where wanted(memory[i].date) {
                let point = memory[i]
                guard point.pressure != .unknown else { continue }
                let prior = i > 0 && continuous(memory[i - 1].date, point.date, 900) ? memory[i - 1].pressure : nil
                guard point.pressure != prior else { continue }
                if point.pressure == .normal && prior != .warning && prior != .critical { continue }
                let title = point.pressure == .normal ? "메모리 압력 정상 복귀" : "메모리 압력 " + point.pressure.label
                rows.append(.init(point.date, .memory, title, memoryText(point.used) + " 사용 중", .memory))
            }
        }
        if category == nil || category == .power {
            for i in power.indices.dropFirst().reversed() where wanted(power[i].date) {
                let a = power[i - 1], b = power[i]
                guard a.connected != b.connected, b.startsSegment != true, continuous(a.date, b.date, 900) else { continue }
                rows.append(.init(b.date, .power, b.connected ? "전원 연결" : "전원 분리", "배터리 \(b.level)%", .battery))
            }
        }
        if category == nil || category == .disk {
            for i in disk.indices.dropFirst().reversed() where wanted(disk[i].date) {
                let a = disk[i - 1], b = disk[i]
                guard a.total == b.total, a.total > 0, (0...a.total).contains(a.free), (0...b.total).contains(b.free),
                      abs(b.free - a.free) >= 100_000_000, continuous(a.date, b.date, 4800) else { continue }
                rows.append(.init(b.date, .disk, "여유 공간 " + changeText(b.free - a.free),
                                  diskText(a.free) + " → " + diskText(b.free), .overview))
            }
        }
        if case .latest = scope { return Array(rows.suffix(1)) }
        if category == nil || category == .report {
            rows += ReportList.activity(reports.filter { wanted($0.date) })
        }
        return rows.sorted { $0.date > $1.date }
    }
}
