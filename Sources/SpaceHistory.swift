import Foundation

enum SpacePeriod: Int, CaseIterable {
    case previous = 0, yesterday = 1, week = 7, month = 30

    var label: String {
        switch self {
        case .previous: return "직전"
        case .yesterday: return "어제"
        case .week: return "7일 전"
        case .month: return "30일 전"
        }
    }

    func baseline<T>(_ values: [T], relativeTo end: Date, date: KeyPath<T, Date>) -> T? {
        let calendar = Calendar.current
        guard let target = calendar.date(byAdding: .day, value: -rawValue, to: end) else { return nil }
        let prior = values.filter { item in
            let when = item[keyPath: date]
            return when < end && (self == .previous || calendar.isDate(when, inSameDayAs: target))
        }
        return prior.min { abs($0[keyPath: date].timeIntervalSince(target)) < abs($1[keyPath: date].timeIntervalSince(target)) }
    }

    func volume(_ points: [VolumePoint], latest: VolumePoint?) -> VolumePoint? {
        guard let end = latest, end.total > 0, end.free >= 0, end.free <= end.total,
              let start = baseline(points, relativeTo: end.date, date: \.date),
              start.total == end.total, start.free >= 0, start.free <= start.total else { return nil }
        return start
    }
}

struct FolderComparison: Identifiable {
    let folder: Watched
    let start: FolderTotal?
    let end: FolderTotal?
    let note: String?
    var id: String { folder.id }
    var change: Int64? {
        guard let start, let end, note == nil else { return nil }
        return end.bytes - start.bytes
    }
    var rapid: Bool {
        guard let delta = change, let start else { return false }
        return delta >= 1_000_000_000 || delta >= max(100_000_000, start.bytes / 2)
    }

    init(_ folder: Watched, period: SpacePeriod, failed: Bool, now: Date) {
        self.folder = folder
        let last = folder.last
        end = last.map { FolderTotal(date: $0.date, bytes: $0.bytes) }
        var totals = folder.daily ?? []
        if let previous = folder.before, !previous.partial {
            totals.append(FolderTotal(date: previous.date, bytes: previous.bytes))
        }
        if period == .previous, let old = folder.before, !old.partial, old.date < (last?.date ?? .distantPast) {
            start = FolderTotal(date: old.date, bytes: old.bytes)
        } else if period != .previous {
            start = period.baseline(totals, relativeTo: now, date: \.date)
        } else { start = nil }
        if failed { note = "최근 측정 실패" }
        else if let last {
            if last.partial || (period == .previous && folder.before?.partial == true) { note = "일부만 측정됨" }
            else if last.date > now || (period != .previous && !Calendar.current.isDate(last.date, inSameDayAs: now)) {
                note = "새 측정 필요"
            } else if start == nil { note = "비교 기록 없음" }
            else { note = nil }
        } else { note = "첫 측정 필요" }
    }
}

struct WatchLocation: Identifiable {
    let url: URL
    let name: String
    var page: Page?
    var id: String { url.path }
}

extension Layout {
    var watchLocations: [WatchLocation] {
        [
            .init(url: home.appendingPathComponent("Downloads"), name: "다운로드", page: .tidy),
            .init(url: home.appendingPathComponent("Library/Developer/Xcode/DerivedData"), name: "Xcode 빌드 캐시", page: .dev),
            .init(url: home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms"), name: "Docker 가상 디스크"),
            .init(url: claude.appendingPathComponent("projects"), name: "Claude Code 프로젝트", page: .agents),
            .init(url: codex.appendingPathComponent("sessions"), name: "Codex 세션", page: .agents),
            .init(url: URL(fileURLWithPath: "/Applications"), name: "응용 프로그램", page: .apps)
        ]
    }
}
