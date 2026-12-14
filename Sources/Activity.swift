import Foundation

// Only system measurements and counts belong in persistent events.
struct HouseEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case trash, empty, sort, autoSort, undo, uninstall, sleep
    }
    let kind: Kind
    let date: Date
    var count: Int?
    var bytes: Int64?
    var start: Date?
    var before: Int?
    var after: Int?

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
        }
    }
}

struct ActivityRow: Identifiable {
    enum Category: String, CaseIterable {
        case memory = "메모리", power = "전원", disk = "저장 공간", cleanup = "정리", sleep = "잠자기"
        var symbol: String {
            switch self {
            case .memory: return "memorychip"
            case .power: return "bolt.fill"
            case .disk: return "internaldrive"
            case .cleanup: return "trash"
            case .sleep: return "moon.zzz.fill"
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
                         events: [HouseEvent], now: Date = Date()) -> [Self] {
        let recent = HouseEvent.retained(events, now: now)
        var rows = recent.map(\.row)
        let wakes = recent.filter { $0.kind == .sleep }.map(\.date)
        func continuous(_ from: Date, _ to: Date, _ limit: Double) -> Bool {
            (0..<limit).contains(to.timeIntervalSince(from)) && !wakes.contains { $0 > from && $0 <= to }
        }
        var last: MemoryPoint?
        for point in memory {
            defer { last = point }
            guard point.pressure != .unknown else { continue }
            let prior = last.flatMap { continuous($0.date, point.date, 900) ? $0.pressure : nil }
            guard point.pressure != prior else { continue }
            if point.pressure == .normal && prior != .warning && prior != .critical { continue }
            let title = point.pressure == .normal ? "메모리 압력 정상 복귀" : "메모리 압력 " + point.pressure.label
            rows.append(.init(point.date, .memory, title, memoryText(point.used) + " 사용 중", .memory))
        }
        for (a,b) in zip(power, power.dropFirst()) where a.connected != b.connected && continuous(a.date, b.date, 900) {
            rows.append(.init(b.date, .power, b.connected ? "전원 연결" : "전원 분리", "배터리 \(b.level)%", .battery))
        }
        for (a,b) in zip(disk, disk.dropFirst()) where continuous(a.date, b.date, 4800) {
            guard a.total == b.total, b.free >= 0, a.free >= 0, abs(b.free - a.free) >= 100_000_000 else { continue }
            rows.append(.init(b.date, .disk, "여유 공간 " + changeText(b.free - a.free),
                              diskText(a.free) + " → " + diskText(b.free), .overview))
        }
        return rows.filter { (0...86400).contains(now.timeIntervalSince($0.date)) }.sorted { $0.date > $1.date }
    }
}
