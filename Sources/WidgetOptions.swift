import Foundation

enum DachsMood: CaseIterable {
    case calm, pressure, busy, space, low, charging, waiting

    var pose: Pose {
        switch self {
        case .calm: return .rest
        case .pressure: return .listen
        case .busy: return .run
        case .space: return .dig
        case .low: return .sleep
        case .charging: return .stretch
        case .waiting: return .peek
        }
    }

    var title: String {
        switch self {
        case .calm: return "편안해요"
        case .pressure: return "메모리 압력 높음"
        case .busy: return "CPU 부하 지속"
        case .space: return "여유 공간 부족"
        case .low: return "배터리 부족"
        case .charging: return "충전 중"
        case .waiting: return "측정 대기 중"
        }
    }

    static func resolve(pressure: MemoryPressure?, busy: Bool, disk: VolumePoint?, battery: BatteryReading?) -> Self {
        if pressure == .warning || pressure == .critical { return .pressure }
        if let battery, battery.state == .discharging, let level = battery.level, level <= 10 { return .low }
        if let disk, disk.total > 0, disk.free >= 0, disk.free < disk.total / 20 { return .space }
        if busy { return .busy }
        if battery?.state == .charging { return .charging }
        return pressure == .normal ? .calm : .waiting
    }
}

enum WidgetSkin: String, CaseIterable, Codable {
    case grove, coast, moon, snow, bloom, cream, walnut, graphite
    var title: String {
        switch self {
        case .grove: return "초록 산책"
        case .coast: return "바닷가 노을"
        case .moon: return "달빛 숲"
        case .snow: return "눈 내린 밤"
        case .bloom: return "벚꽃길"
        case .cream: return "바닐라"
        case .walnut: return "월넛"
        case .graphite: return "그래파이트"
        }
    }
    var dark: Bool { [.moon, .snow, .walnut, .graphite].contains(self) }
}

enum WidgetContent: String, CaseIterable, Codable {
    case summary, cpu, memory, disk, battery, network
    var label: String {
        switch self {
        case .summary: return "내 Mac"
        case .cpu: return "CPU"
        case .memory: return "메모리"
        case .disk: return "여유 공간"
        case .battery: return "배터리"
        case .network: return "네트워크"
        }
    }
    var page: Page {
        switch self {
        case .summary, .cpu: return .mac
        case .memory: return .memory
        case .disk: return .overview
        case .network: return .network
        case .battery: return .battery
        }
    }
}

struct WidgetOptions: Equatable, Codable {
    var enabled = false
    var floating = false
    var compact = false
    var content = WidgetContent.summary
    var skin = WidgetSkin.grove
    var fixedPose: Pose?
    var width: CGFloat { compact ? 176 : 352 }
    var height: CGFloat { 176 }
}

extension Pose {
    var title: String {
        switch self {
        case .sniff: return "킁킁"
        case .stretch: return "기지개"
        case .listen: return "귀 쫑긋"
        case .retrieve: return "폴더 배달"
        case .peek: return "빼꼼"
        case .rest: return "쉬는 중"
        case .run: return "달리기"
        case .sleep: return "쿨쿨"
        case .dig: return "땅 파기"
        }
    }
}

extension HouseModel {
    func mood(memory: MemoryMonitor, battery: BatteryMonitor) -> DachsMood {
        DachsMood.resolve(pressure: memory.reading?.pressure, busy: memory.diagnostics.load.sustained,
                          disk: disk, battery: battery.reading)
    }
}
