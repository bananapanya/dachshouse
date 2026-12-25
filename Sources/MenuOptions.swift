import Foundation

enum MenuMetric: String, CaseIterable {
    case dashboard, cpu, memory, disk, battery, network
    var glyphs: [MenuGlyph] {
        MenuGlyph.allCases.filter {
            if $0 == .chart { return self == .cpu || self == .network }
            if $0 == .mood { return self == .dashboard }
            // The battery's standard icon is already a drawn gauge.
            if $0 == .gauge { return measuresFraction && self != .battery }
            if $0.measures { return measuresFraction }
            return true
        }
    }
    /// Metrics with a 0–100% reading that a gauge or ring can show.
    var measuresFraction: Bool { self == .cpu || self == .memory || self == .disk || self == .battery }
    /// Short name used when several values share the integrated item.
    var shortTitle: String {
        switch self {
        case .dashboard: return ""
        case .cpu: return "CPU"
        case .memory: return "메모리"
        case .disk: return "디스크"
        case .battery: return "배터리"
        case .network: return ""
        }
    }
    var title: String {
        switch self {
        case .dashboard: return "통합"
        case .network: return "네트워크"
        case .cpu: return "CPU"
        case .memory: return "메모리"
        case .disk: return "저장 공간"
        case .battery: return "배터리"
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: return "desktopcomputer"
        case .network: return "network" // The value beside it already starts with ↓ and ↑.
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .battery: return "battery.100percent"
        }
    }
}

enum DachsHeader: String, CaseIterable {
    case house, portrait, mood, delivery, nap, runner
    var title: String {
        switch self {
        case .house: return "닥스 하우스"
        case .portrait: return "빼꼼"
        case .mood: return "상태 닥스"
        case .delivery: return "폴더 배달"
        case .nap: return "낮잠"
        case .runner: return "달리기"
        }
    }
}

enum MenuGlyph: String, CaseIterable {
    case standard, gauge, gaugeValue, ring, dachs, face, mood, portrait, nap, runner, sprint, paw, heart, chart, none
    var runs: Bool { self == .runner || self == .sprint }
    /// Drawn from the current reading rather than a fixed picture.
    var measures: Bool { self == .gauge || self == .gaugeValue || self == .ring }
    var supportsPet: Bool { self == .face || self == .mood || self == .portrait || self == .nap || runs }

    func petPose(mood: DachsMood) -> PetPose {
        switch self {
        case .portrait: return .peek
        case .nap: return .nap
        case .runner, .sprint: return .run
        case .mood: return mood.petPose
        default: return .face
        }
    }

    func label(for metric: MenuMetric) -> String {
        metric == .battery && self == .standard ? "배터리" : label
    }

    var label: String {
        switch self {
        case .standard: return "기본"
        case .gauge: return "게이지"
        case .gaugeValue: return "숫자 게이지"
        case .ring: return "링"
        case .dachs: return "닥스"
        case .face: return "동물 얼굴"
        case .mood: return "상태 닥스"
        case .portrait: return "빼꼼"
        case .nap: return "낮잠"
        case .runner: return "달리기"
        case .sprint: return "컬러 달리기"
        case .heart: return "하트"
        case .paw: return "발바닥"
        case .chart: return "그래프"
        case .none: return "값만"
        }
    }
}

struct MenuOptions {
    var settings: [String: String]

    var age: DachsAge {
        get { settings["age"].flatMap(DachsAge.init(rawValue:)) ?? .adult }
        set { settings["age"] = newValue.rawValue }
    }
    var header: DachsHeader {
        get { settings["header"].flatMap(DachsHeader.init(rawValue:)) ?? .house }
        set { settings["header"] = newValue.rawValue }
    }

    subscript(metric: MenuMetric) -> MenuGlyph {
        get {
            if let raw = settings[metric.rawValue], let glyph = MenuGlyph(rawValue: raw), metric.glyphs.contains(glyph) {
                return glyph
            }
            return metric == .dashboard ? .dachs : .standard
        }
        set {
            settings[metric.rawValue] = newValue.rawValue
            let key = metric.rawValue + "Pet"
            if newValue == .dachs { settings[key] = nil }
            if newValue.runs { settings[key + "Color"] = newValue == .runner ? "mono" : "color" }
            if newValue == .face && settings[key] == nil { settings[key] = MenuPet.dachshund.rawValue }
        }
    }

    // A missing choice keeps the original artwork, growth stage and runner.
    func pet(for metric: MenuMetric) -> MenuPet? {
        let glyph = self[metric]
        guard glyph.supportsPet else { return nil }
        return settings[metric.rawValue + "Pet"].flatMap(MenuPet.init(rawValue:)) ??
            (glyph == .face ? .dachshund : nil)
    }

    /// The running dog of an item, unless values gathered into the integrated item take its place.
    func runner(_ metric: MenuMetric) -> MenuRunner.Look? {
        guard self[metric].runs, metric != .dashboard || parts.isEmpty else { return nil }
        return MenuRunner.Look(age: age, color: self[metric] == .sprint, pet: pet(for: metric))
    }

    mutating func select(_ pet: MenuPet, for metric: MenuMetric) {
        settings[metric.rawValue + "Pet"] = pet.rawValue
        if !self[metric].supportsPet { self[metric] = .face }
    }
    func petInColor(_ metric: MenuMetric) -> Bool {
        let glyph = self[metric]
        return glyph.runs ? glyph == .sprint : settings[metric.rawValue + "PetColor"] != "mono"
    }

    mutating func setPetColor(_ color: Bool, for metric: MenuMetric) {
        if self[metric].runs { self[metric] = color ? .sprint : .runner }
        else { settings[metric.rawValue + "PetColor"] = color ? "color" : "mono" }
    }

    /// Values gathered into the integrated item, in menu bar order. Empty keeps the original icon and pressure.
    var parts: [MenuMetric] {
        get {
            (settings["parts"] ?? "").split(separator: ",").compactMap { MenuMetric(rawValue: String($0)) }
                .filter { $0 != .dashboard }
        }
        set {
            let unique = MenuMetric.allCases.filter { $0 != .dashboard && newValue.contains($0) }
            settings["parts"] = unique.isEmpty ? nil : unique.map(\.rawValue).joined(separator: ",")
            if unique.isEmpty { onlyHoldsParts = false }
        }
    }
    /// The integrated item was off until values were gathered into it, so splitting them hides it again.
    var onlyHoldsParts: Bool {
        get { settings["partsOnly"] != nil }
        set { settings["partsOnly"] = newValue ? "yes" : nil }
    }
    var partStyle: MenuPartStyle {
        get { settings["partStyle"].flatMap(MenuPartStyle.init(rawValue:)) ?? .icons }
        set { settings["partStyle"] = newValue.rawValue }
    }
    /// How icon and value of one item are combined, as a user would describe it.
    func layout(_ metric: MenuMetric, valueVisible: Bool) -> MenuLayout {
        let glyph = glyph(metric, valueVisible: valueVisible)
        if glyph == .none { return .value }
        return valueVisible || glyph == .gaugeValue ? .both : .icon
    }

    func showsValue(_ metric: MenuMetric) -> Bool {
        if let value = settings[metric.rawValue + "Value"] { return value != "off" }
        return metric != .dashboard
    }
    mutating func setValue(_ visible: Bool, for metric: MenuMetric) {
        settings[metric.rawValue + "Value"] = visible ? "on" : "off"
    }
    // Old battery preferences can hide the percentage independently of the icon picker.
    func glyph(_ metric: MenuMetric, valueVisible: Bool) -> MenuGlyph {
        let selected = self[metric]
        return !valueVisible && selected == .none ? .standard : selected
    }
    var diskValue: DiskMenuValue {
        get { settings["diskMode"].flatMap(DiskMenuValue.init(rawValue:)) ?? .free }
        set { settings["diskMode"] = newValue.rawValue }
    }
    var networkValue: NetworkMenuValue {
        get { settings["networkMode"].flatMap(NetworkMenuValue.init(rawValue:)) ?? .both }
        set { settings["networkMode"] = newValue.rawValue }
    }
}

enum MenuLayout: String, CaseIterable {
    case icon = "아이콘만", value = "값만", both = "함께"
}

enum MenuPartStyle: String, CaseIterable {
    case icons = "아이콘 + 값", rings = "링 + 값", labels = "이름 + 값"
}

enum NetworkMenuValue: String, CaseIterable {
    case both = "다운로드와 업로드", download = "다운로드", upload = "업로드"
    func bars(_ history: TransferHistory) -> [Double] {
        guard history.rate != nil else { return [] }
        let recent = history.samples.suffix(12)
        let speeds = recent.suffix(from: recent.lastIndex(where: \.startsSegment) ?? recent.startIndex).map { rate in
            switch self {
            case .both: return rate.down + rate.up
            case .download: return rate.down
            case .upload: return rate.up
            }
        }
        let peak = max(1, speeds.max() ?? 0)
        return speeds.map { $0 / peak }
    }
    func text(_ rate: TransferRate?) -> String {
        guard let rate else { return "—" }
        let down = "↓" + TransferRate.text(rate.down, compact: true)
        let up = "↑" + TransferRate.text(rate.up, compact: true)
        switch self {
        case .both: return down + " " + up
        case .download: return down
        case .upload: return up
        }
    }
}

enum DiskMenuValue: String, CaseIterable {
    case free = "여유 공간", used = "사용 중", percent = "사용률"
    func text(_ disk: VolumePoint?) -> String {
        guard let disk, disk.total > 0, disk.free >= 0 else { return "—" }
        let used = max(0, disk.total - disk.free)
        switch self {
        case .free: return diskText(disk.free)
        case .used: return diskText(used)
        case .percent: return "\(Int((100 * Double(used) / Double(disk.total)).rounded()))%"
        }
    }
}

extension VolumePoint {
    /// The rest of the used share, so the two always add up to 100.
    var freePercent: Int? { valid ? 100 - Int((100 * Double(total - free) / Double(total)).rounded()) : nil }
    var freeText: String { freePercent.map { diskText(free) + " · \($0)%" } ?? "—" }
}

func cpuPercent(_ value: Double?) -> String {
    value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
}
