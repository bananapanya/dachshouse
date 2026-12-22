import Foundation

enum DachsMood: CaseIterable {
    case calm, pressure, busy, space, low, charging, waiting

    var petPose: PetPose {
        switch self {
        case .calm: return .face
        case .pressure: return .alert
        case .busy: return .run
        case .space: return .sweat
        case .low: return .nap
        case .charging: return .charge
        case .waiting: return .peek
        }
    }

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
        case .calm: return "압력 정상"
        case .pressure: return "메모리 압력 높음"
        case .busy: return "CPU 부하 지속"
        case .space: return "여유 공간 부족"
        case .low: return "배터리 부족"
        case .charging: return "충전 중"
        case .waiting: return "측정 대기 중"
        }
    }

    static func lowBattery(_ battery: BatteryReading?) -> Bool {
        guard let battery, battery.state == .discharging, let level = battery.level else { return false }
        return level <= 10
    }

    static func lowSpace(_ disk: VolumePoint?) -> Bool {
        guard let disk, disk.valid else { return false }
        return Double(disk.free) / Double(disk.total) < 0.05
    }

    static func resolve(pressure: MemoryPressure?, busy: Bool, disk: VolumePoint?, battery: BatteryReading?) -> Self {
        if pressure == .warning || pressure == .critical { return .pressure }
        if lowBattery(battery) { return .low }
        if lowSpace(disk) { return .space }
        if busy { return .busy }
        if battery?.state == .charging { return .charging }
        return pressure == .normal ? .calm : .waiting
    }
}

enum WidgetSkin: String, CaseIterable, Codable {
    case liquid, frost, berry, mint, lavender, neon
    case porcelain, terminal, blueprint, aurora, grove, coast, moon, snow, bloom, cream, walnut, graphite
    /// Follows the app's theme and its light or dark mode. The rest of this row holds one theme and one mode each.
    case house
    case monoDay, monoNight, oceanDay, oceanNight, nordicDay, nordicNight, mintDay, mintNight
    case forestDay, forestNight, sunsetDay, sunsetNight, roseDay, roseNight, irisDay, irisNight

    static let scenes = Array(allCases.prefix { $0 != .house })
    static let tones = Array(allCases.drop { $0 != .house })

    func resolved(night: Bool) -> WidgetSkin {
        guard self == .house else { return self }
        switch HouseTheme.current {
        case .walnut: return night ? .walnut : .cream
        case .mono: return night ? .monoNight : .monoDay
        case .ocean: return night ? .oceanNight : .oceanDay
        case .nordic: return night ? .nordicNight : .nordicDay
        case .mint: return night ? .mintNight : .mintDay
        case .forest: return night ? .forestNight : .forestDay
        case .sunset: return night ? .sunsetNight : .sunsetDay
        case .rose: return night ? .roseNight : .roseDay
        case .iris: return night ? .irisNight : .irisDay
        }
    }

    var title: String {
        switch self {
        case .house: return "앱 테마"
        case .monoDay: return "모노 라이트"
        case .monoNight: return "모노 다크"
        case .oceanDay: return "오션 라이트"
        case .oceanNight: return "오션 다크"
        case .nordicDay: return "노르딕 라이트"
        case .nordicNight: return "노르딕 다크"
        case .mintDay: return "민트 라이트"
        case .mintNight: return "민트 다크"
        case .forestDay: return "포레스트 라이트"
        case .forestNight: return "포레스트 다크"
        case .sunsetDay: return "선셋 라이트"
        case .sunsetNight: return "선셋 다크"
        case .roseDay: return "로즈 라이트"
        case .roseNight: return "로즈 다크"
        case .irisDay: return "아이리스 라이트"
        case .irisNight: return "아이리스 다크"
        case .liquid: return "리퀴드"
        case .frost: return "서리 유리"
        case .berry: return "딸기 우유"
        case .mint: return "민트 소다"
        case .lavender: return "라벤더 꿈"
        case .neon: return "네온 나이트"
        case .porcelain: return "포슬린"
        case .terminal: return "터미널"
        case .blueprint: return "청사진"
        case .aurora: return "오로라"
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
    var glass: Bool { self == .liquid || self == .frost }
}

enum WidgetEffect: String, CaseIterable, Codable {
    case still, sheen, twinkle, bubbles, snow, paws
    var title: String {
        switch self {
        case .still: return "없음"
        case .sheen: return "빛결"
        case .twinkle: return "반짝임"
        case .bubbles: return "물방울"
        case .snow: return "눈송이"
        case .paws: return "발자국"
        }
    }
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

enum WidgetLayout: String, CaseIterable, Codable {
    case instruments, mix, dials, gauges, history, columns, compare
    case vitals, week, companion, classic, clock, track, strip
    var usesContent: Bool { ![.mix, .vitals, .week, .dials, .compare].contains(self) }
    var title: String {
        switch self {
        case .dials: return "심플 링"
        case .columns: return "막대"
        case .compare: return "비교"
        case .companion: return "친구"
        case .instruments: return "대시보드"
        case .mix: return "모아보기"
        case .history: return "추이"
        case .vitals: return "진단"
        case .week: return "주간"
        case .classic: return "풍경"
        case .gauges: return "링"
        case .clock: return "시계"
        case .track: return "산책"
        case .strip: return "미니 바"
        }
    }
    var symbol: String {
        switch self {
        case .dials: return "circle.grid.2x2"
        case .columns: return "chart.bar.fill"
        case .compare: return "chart.xyaxis.line"
        case .companion: return "pawprint.fill"
        case .instruments: return "square.grid.2x2.fill"
        case .mix: return "rectangle.split.2x2"
        case .history: return "waveform.path.ecg"
        case .vitals: return "stethoscope"
        case .week: return "calendar"
        case .classic: return "photo"
        case .gauges: return "circle.dashed"
        case .clock: return "clock"
        case .track: return "flag.checkered"
        case .strip: return "rectangle.compress.vertical"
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
    var age: DachsAge?
    var layout: WidgetLayout?
    var hideMascot: Bool?
    var pet: MenuPet?
    var petPose: PetPose?
    var channels: [WidgetContent]?
    var movement: WidgetMovement?
    var monochromeDachs: Bool?
    var effect: WidgetEffect?

    var decoration: WidgetEffect {
        get { effect ?? .still }
        set { effect = newValue == .still ? nil : newValue }
    }

    var metrics: [WidgetContent] {
        var list = [WidgetContent]()
        for item in channels ?? [] where item != .summary && !list.contains(item) {
            list.append(item)
            if list.count == 4 { break }
        }
        return list.count >= 2 ? list : [.cpu, .memory, .disk, .battery]
    }

    var needsNetwork: Bool { design == .mix ? metrics.contains(.network) : design.usesContent && content == .network }
    var usesDachsMotion: Bool { design == .track && (pet == nil || pet == .longhairedDachshund) }
    var displayName: String { design.usesContent ? content.label + " · " + design.title : design.title }

    mutating func toggle(_ metric: WidgetContent) {
        guard metric != .summary else { return }
        var items = metrics
        if let index = items.firstIndex(of: metric) {
            guard items.count > 2 else { return }
            items.remove(at: index)
        } else if items.count < 4 { items.append(metric) }
        channels = items
    }

    func dialMetrics(hasBattery: Bool) -> [WidgetContent] {
        hasBattery ? [.cpu, .memory, .disk, .battery] : [.cpu, .memory, .disk]
    }

    func destination(at point: CGPoint, hasBattery: Bool = true) -> Page {
        if design == .compare { return .mac }
        if design == .dials {
            let list = dialMetrics(hasBattery: hasBattery)
            let column = compact ? (point.x < width / 2 ? 0 : 1) : Int(max(0, min(1, point.x / width)) * CGFloat(list.count))
            let row = compact && point.y >= height / 2 ? 2 : 0
            return list[min(list.count - 1, column + row)].page
        }
        if design == .vitals { return point.y >= height - Self.activityHeight ? .activity : .diagnosis }
        if design == .week { return .care }
        guard design == .mix else { return content.page }
        let column = point.x < width / 2 ? 0 : 1
        if metrics.count == 2 { return metrics[column].page }
        if metrics.count == 3 {
            return metrics[column == 0 ? 0 : (point.y < height / 2 ? 1 : 2)].page
        }
        return metrics[column + (point.y < height / 2 ? 0 : 2)].page
    }
    var design: WidgetLayout {
        get { layout ?? .classic }
        set { layout = newValue }
    }
    var width: CGFloat { compact ? 176 : 352 }
    var height: CGFloat { design == .strip ? 72 : 176 }
    static let activityHeight: CGFloat = 41

    func shows(_ preset: WidgetPreset) -> Bool {
        design == preset.layout && (!design.usesContent || content == preset.content)
    }

    mutating func apply(_ preset: WidgetPreset) {
        design = preset.layout
        content = preset.content
        skin = preset.skin
        if design == .track { movement = .run }
    }
}

extension WidgetOptions {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decode(T.self, forKey: key) }
        self.init()
        enabled = value(.enabled) ?? enabled
        floating = value(.floating) ?? floating
        compact = value(.compact) ?? compact
        content = value(.content) ?? content
        skin = value(.skin) ?? skin
        fixedPose = value(.fixedPose)
        age = value(.age)
        layout = value(.layout)
        hideMascot = value(.hideMascot)
        pet = value(.pet)
        petPose = value(.petPose)
        let saved: [SavedWidgetElement<WidgetContent>]? = value(.channels)
        channels = saved?.compactMap(\.value)
        // Keep a surviving tile even if its partner was added by a newer version.
        if let saved, saved.count > 1, let channels, channels.count == 1, let only = channels.first, only != .summary {
            self.channels = [only, only == .cpu ? .memory : .cpu]
        }
        movement = value(.movement)
        monochromeDachs = value(.monochromeDachs)
        effect = value(.effect)
    }
}

enum WidgetMovement: String, Codable, CaseIterable {
    case run, day, rest, stretch, listen
    var title: String {
        switch self {
        case .run: return "CPU 달리기"
        case .day: return "닥스의 하루"
        case .rest: return "새근새근"
        case .stretch: return "기지개"
        case .listen: return "귀 쫑긋"
        }
    }
}

struct WidgetPreset: Identifiable {
    let id: String
    let layout: WidgetLayout
    let content: WidgetContent
    let skin: WidgetSkin

    static let all: [Self] = [
        .init(id: "내 Mac 한눈에", layout: .instruments, content: .summary, skin: .porcelain),
        .init(id: "리퀴드 링", layout: .dials, content: .summary, skin: .liquid),
        .init(id: "딸기 친구", layout: .companion, content: .summary, skin: .berry),
        .init(id: "CPU 막대", layout: .columns, content: .cpu, skin: .neon),
        .init(id: "부하 비교", layout: .compare, content: .summary, skin: .frost),
        .init(id: "민트 링", layout: .gauges, content: .memory, skin: .mint),
        .init(id: "CPU 추이", layout: .history, content: .cpu, skin: .terminal),
        .init(id: "메모리 구성", layout: .instruments, content: .memory, skin: .aurora),
        .init(id: "저장 공간", layout: .instruments, content: .disk, skin: .graphite),
        .init(id: "배터리 잔량", layout: .instruments, content: .battery, skin: .grove),
        .init(id: "전송 속도", layout: .instruments, content: .network, skin: .blueprint),
        .init(id: "Mac 진단", layout: .vitals, content: .summary, skin: .graphite),
        .init(id: "주간 요약", layout: .week, content: .summary, skin: .porcelain),
        .init(id: "벚꽃 시계", layout: .clock, content: .summary, skin: .bloom),
        .init(id: "달리는 닥스", layout: .track, content: .cpu, skin: .coast),
        .init(id: "앱 테마 요약", layout: .instruments, content: .summary, skin: .house),
        .init(id: "오션 추이", layout: .history, content: .memory, skin: .oceanNight),
        .init(id: "아이리스 모음", layout: .mix, content: .summary, skin: .irisNight)
    ]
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
