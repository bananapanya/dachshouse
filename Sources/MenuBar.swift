import SwiftUI

// Menu bar images need a point size. Reuse the bundled poses at their native resolution.
private enum DachsStatusArt {
    static func chart(_ fractions: [Double]) -> NSImage {
        let result = NSImage(size: NSSize(width: 30, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            for (offset, fraction) in fractions.reversed().enumerated() {
                let height = max(1, (min(1, fraction) * rect.height).rounded())
                let x = rect.maxX - 2 - CGFloat(offset) * 2.5
                NSRect(x: x, y: 0, width: 1.5, height: height).fill()
            }
            return true
        }
        result.isTemplate = true
        return result
    }

    private static let cache = NSCache<NSString, NSImage>()
    static func pose(_ pose: Pose, age: DachsAge) -> NSImage? {
        let key = (age.rawValue + "-" + pose.rawValue) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = DachsArt.image(pose, age: age)?.copy() as? NSImage,
              image.size.height > 0, image.size.width > 0 else { return nil }
        let scale = min(30 / image.size.width, 18 / image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        cache.setObject(image, forKey: key)
        return image
    }

    static let house: NSImage? = {
        let icon = Bundle.main.url(forResource: "DachsHouse", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
        icon?.size = NSSize(width: 21, height: 21)
        return icon
    }()
}

struct MenuReadout {
    let picture: NSImage?
    let inColor: Bool
    let pet: MenuPet?
    let text: String?
    /// What VoiceOver reads, including values drawn inside the picture or left out of the item.
    let name: String
    var image: Image? { picture.map { Image(nsImage: $0).renderingMode(inColor ? .original : .template) } }

    /// The 0–1 reading a gauge or ring draws. Disk counts used space so every gauge fills as it gets busier.
    @MainActor static func fraction(_ metric: MenuMetric, model: HouseModel, memory: MemoryMonitor, battery: BatteryMonitor) -> Double? {
        switch metric {
        case .cpu: return memory.cpu?.busy
        case .memory: return memory.reading.map { Double($0.used) / Double(max($0.total, 1)) }
        case .disk: return model.disk.map { Double(max(0, $0.total - $0.free)) / Double(max($0.total, 1)) }
        case .battery: return battery.reading?.level.map { Double($0) / 100 }
        case .dashboard, .network: return nil
        }
    }

    @MainActor static func value(_ metric: MenuMetric, model: HouseModel, memory: MemoryMonitor,
                                 battery: BatteryMonitor, network: NetworkMonitor) -> String {
        switch metric {
        case .dashboard: return memory.reading?.pressure.label ?? "—"
        case .network: return model.menuOptions.networkValue.text(network.history.rate)
        case .cpu: return cpuPercent(memory.cpu?.busy)
        case .memory: return memory.menuValue.text(memory.reading)
        case .disk: return model.menuOptions.diskValue.text(model.disk)
        case .battery: return battery.reading?.levelText ?? "—"
        }
    }

    @MainActor static func gauge(_ metric: MenuMetric, inside: Bool, model: HouseModel, memory: MemoryMonitor,
                                 battery: BatteryMonitor) -> NSImage {
        let fraction = fraction(metric, model: model, memory: memory, battery: battery)
        let number = fraction.map { "\(Int(($0 * 100).rounded()))" } ?? "—"
        return MenuArt.gauge(fraction, battery: metric == .battery, charging: battery.reading?.state == .charging,
                             text: inside ? number : nil)
    }

    @MainActor init(_ metric: MenuMetric, model: HouseModel, memory: MemoryMonitor, battery: BatteryMonitor, network: NetworkMonitor) {
        func spoken(_ metric: MenuMetric) -> String {
            let value = Self.value(metric, model: model, memory: memory, battery: battery, network: network)
            let title = metric == .dashboard ? "DachsHouse, 메모리 압력" : metric.title
            return value == "—" ? title : title + " " + value
        }
        let visible = metric == .battery ? battery.showPercentage : model.menuOptions.showsValue(metric)
        let glyph = model.menuOptions.glyph(metric, valueVisible: visible)
        let age = model.menuOptions.age
        let pet = model.menuOptions.pet(for: metric) // A local: the drawing closure below runs before every property is set.
        self.pet = pet
        let parts = metric == .dashboard ? model.menuOptions.parts : []
        func percent(_ metric: MenuMetric) -> String {
            Self.fraction(metric, model: model, memory: memory, battery: battery).map { "\(Int(($0 * 100).rounded()))" } ?? "-"
        }
        let charging = battery.reading?.state == .charging ? "charging" : ""
        if !parts.isEmpty {
            let style = model.menuOptions.partStyle
            let label = parts.map(spoken).joined(separator: ", ")
            name = label
            inColor = false
            // The values are in the name. What a ring or the battery draws beyond them is the percentage and the charging mark.
            let drawn = parts.map { percent($0) }.joined(separator: ",")
            picture = MenuArt.stable(metric.rawValue, key: ["parts", style.rawValue, drawn, charging, label].joined(separator: "|")) {
                MenuArt.named(MenuArt.strip(parts.map { part -> (icon: NSImage?, text: String) in
                    let value = Self.value(part, model: model, memory: memory, battery: battery, network: network)
                    switch style {
                    case .labels:
                        return (nil, part.shortTitle.isEmpty ? value : part.shortTitle + " " + value)
                    case .rings where part.measuresFraction:
                        return (MenuArt.ring(Self.fraction(part, model: model, memory: memory, battery: battery)), value)
                    default:
                        if part == .battery { return (Self.gauge(.battery, inside: false, model: model, memory: memory, battery: battery), value) }
                        return (MenuArt.symbol(part.symbol), value)
                    }
                }), label)
            }
            text = nil
            return
        }
        func symbol(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil) }
        let mood = glyph == .mood ? model.mood(memory: memory, battery: battery) : .calm
        let bars = glyph != .chart ? [] : metric == .cpu ? memory.cpuSamples : model.menuOptions.networkValue.bars(network.history)
        let label = spoken(metric)
        name = label
        // Colour follows from the glyph and the pet alone, so it is worked out apart from the drawing that is reused.
        let dachsPoses: [MenuMetric: Pose] = [.cpu: .listen, .memory: .retrieve, .disk: .sniff, .battery: .peek, .network: .stretch]
        let wantsColor: Bool
        switch glyph {
        case .dachs: wantsColor = (dachsPoses[metric].map { DachsStatusArt.pose($0, age: age) } ?? DachsStatusArt.house) != nil
        case .face, .mood, .portrait, .nap:
            if pet != nil { wantsColor = model.menuOptions.petInColor(metric) }
            else { wantsColor = DachsStatusArt.pose(glyph == .mood ? mood.pose : (glyph == .portrait ? .peek : .sleep), age: age) != nil }
        case .sprint: wantsColor = true
        default: wantsColor = false
        }
        inColor = wantsColor
        let value = Self.value(metric, model: model, memory: memory, battery: battery, network: network)
        text = visible && glyph != .gaugeValue ? value : nil
        let key = ["\(glyph)", age.rawValue, pet.map { "\($0)" } ?? "", "\(wantsColor)", "\(mood)", percent(metric), charging,
                   bars.map { String(format: "%.3g", $0) }.joined(separator: ","), label].joined(separator: "|")
        picture = MenuArt.stable(metric.rawValue, key: key) {
        let art: NSImage?
        switch glyph {
        case .standard:
            art = metric == .battery ? Self.gauge(.battery, inside: false, model: model, memory: memory, battery: battery)
                : symbol(metric.symbol)
        case .gauge, .gaugeValue:
            art = Self.gauge(metric, inside: glyph == .gaugeValue, model: model, memory: memory, battery: battery)
        case .ring:
            art = MenuArt.ring(Self.fraction(metric, model: model, memory: memory, battery: battery))
        case .dachs:
            art = (dachsPoses[metric].map { DachsStatusArt.pose($0, age: age) } ?? DachsStatusArt.house) ?? symbol("house.fill")
        case .face, .mood, .portrait, .nap:
            if let pet {
                art = PetArt.image(pet, pose: glyph.petPose(mood: mood), color: wantsColor, age: age)
            } else {
                let pose = glyph == .mood ? mood.pose : (glyph == .portrait ? .peek : .sleep)
                art = DachsStatusArt.pose(pose, age: age) ?? symbol("pawprint.fill")
            }
        case .runner, .sprint:
            art = DachsRunner.image(age: age, color: wantsColor, frame: 0, pet: pet)
        case .heart:
            art = symbol("heart.fill")
        case .paw:
            art = symbol("pawprint.fill")
        case .chart:
            art = bars.isEmpty ? symbol(metric.symbol) : DachsStatusArt.chart(bars)
        case .none:
            art = nil
        }
        return art.map { MenuArt.named($0, label) }
        }
    }

    @ViewBuilder var label: some View {
        if let image { image }
        if let text { Text(text).monospacedDigit() }
    }
}

struct MenuBarControls: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var network: NetworkMonitor
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor

    var initialMetric: MenuMetric = .dashboard
    var includesGeneral = false
    private enum Tab { case general, outputs, pets, styling }
    @HouseState private var selection: Tab?
    private var tab: Tab { selection ?? (includesGeneral ? .general : .outputs) }
    @HouseState private var target: MenuMetric?
    private var metric: MenuMetric { target ?? initialMetric }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("설정", selection: Binding(get: { tab }, set: { selection = $0 })) {
                if includesGeneral { Text("일반").tag(Tab.general) }
                Text("메뉴 막대").tag(Tab.outputs)
                Text("강아지·고양이").tag(Tab.pets)
                Text("닥스 꾸미기").tag(Tab.styling)
            }.labelsHidden().pickerStyle(.segmented)
            switch tab {
            case .general: GeneralSettings(model: model)
            case .outputs: outputs
            case .pets:
                MenuPetEditor(model: model, metric: Binding(get: { metric }, set: { target = $0 }),
                              inserted: visibility(metric))
            case .styling: DachsStyleEditor(model: model)
            }
        }.tint(Ink.accent)
    }

    private var outputs: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuGatherPanel(model: model)
            Text("개별 항목").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 2)
            VStack(spacing: 0) {
                ForEach(MenuMetric.allCases.filter { $0 != .dashboard }, id: \.self) { metric in
                    if metric != .cpu { Divider() }
                    row(metric)
                }
            }.padding(.horizontal, 12).panelStyle()
            HStack {
                Picker("메모리", selection: $memory.menuValue) {
                    ForEach(MemoryMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("저장 공간", selection: $model.menuOptions.diskValue) {
                    ForEach(DiskMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }.controlSize(.small)
            Picker("네트워크", selection: $model.menuOptions.networkValue) {
                ForEach(NetworkMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.controlSize(.small)
            if model.menuOptions[.network] == .chart {
                Text("그래프 기준은 최근 12회 최고 속도입니다. 양방향은 다운로드와 업로드를 합산합니다.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("게이지와 링은 사용 중인 비율을 채웁니다. 저장 공간도 사용 중 기준입니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.tint(Ink.accent)
    }

    private func visibility(_ metric: MenuMetric) -> Binding<Bool> {
        MenuVisibility.binding(metric, model: model, memory: memory, battery: battery, network: network)
    }
    private func row(_ metric: MenuMetric) -> some View {
        let enabled = visibility(metric)
        let unavailable = metric == .battery && !battery.hasBattery
        let value = metric == .battery ? $battery.showPercentage : Binding(
            get: { model.menuOptions.showsValue(metric) },
            set: { model.menuOptions.setValue($0, for: metric) }
        )
        let glyph = Binding<MenuGlyph>(get: {
            model.menuOptions.glyph(metric, valueVisible: value.wrappedValue)
        }, set: { icon in
            if icon == .none { value.wrappedValue = true }
            model.menuOptions[metric] = icon
        })
        let output = MenuReadout(metric, model: model, memory: memory, battery: battery, network: network)
        return HStack(spacing: 7) {
            Toggle(metric.title, isOn: enabled).labelsHidden().toggleStyle(.switch)
            Text(metric.title).font(.callout.weight(.medium)).frame(width: 55, alignment: .leading)
            if unavailable {
                Text("내장 배터리 확인 불가").font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                Button {
                    target = metric
                    selection = .pets
                } label: {
                    HStack(spacing: 4) { output.label }
                        .font(.callout).lineLimit(1).minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                        .opacity(enabled.wrappedValue ? 1 : 0.55)
                }.buttonStyle(.plain).help(metric.title + " 강아지·고양이 선택")
                    .accessibilityLabel(metric.title + " 아이콘 꾸미기")
                Picker(metric.title + " 아이콘", selection: glyph) {
                    ForEach(metric.glyphs, id: \.self) { item in
                        Text(item == .mood && output.pet != nil ? "상태 반응" : item.label(for: metric)).tag(item)
                    }
                }.labelsHidden().frame(width: 98)
                Toggle("값", isOn: value).toggleStyle(.checkbox)
                    .disabled(glyph.wrappedValue == .none || glyph.wrappedValue == .gaugeValue)
                    .accessibilityLabel(metric.title + " 값 표시")
            }
        }.frame(height: 43).controlSize(.small).disabled(unavailable)
    }
}

struct StatusPopup: View {
    let metric: MenuMetric
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @HouseState private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if editing {
                MenuBarControls(model: model, initialMetric: metric)
                HStack {
                    Spacer()
                    Button("완료") { editing = false }.buttonStyle(ActionStyle(primary: true))
                }
            } else {
                switch metric {
                case .dashboard: DashboardMenu(model: model, open: open)
                case .network: NetworkMenu()
                case .memory: MemoryMenu(model: model)
                case .battery: BatteryMenu(awake: model.awake)
                case .cpu: cpu
                case .disk: storage
                }
                Divider()
                HStack {
                    Button { open(destination) } label: { Label(openLabel, systemImage: "arrow.up.forward.app") }
                        .buttonStyle(ActionStyle(primary: true))
                    Spacer()
                    Button { editing = true } label: { Label("표시 설정", systemImage: "slider.horizontal.3") }
                        .font(.callout).buttonStyle(.plain).help("메뉴 막대 설정").accessibilityLabel("메뉴 막대 설정")
                    Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                        .buttonStyle(.plain).help("DachsHouse 종료").accessibilityLabel("DachsHouse 종료")
                }
            }
        }.padding(16).frame(width: editing ? 406 : 325).background(Ink.paper).tint(Ink.accent)
            .onDisappear { editing = false }
    }

    private func open(_ page: Page) {
        dismiss()
        model.switchPage(page)
        openWindow(id: "house")
        NSApp.activate()
    }

    private var destination: Page {
        switch metric {
        case .dashboard: return .mac
        case .network: return .network
        case .cpu: return .mac
        case .memory: return .memory
        case .disk: return .overview
        case .battery: return .battery
        }
    }

    private var openLabel: String { destination.rawValue + " 열기" }

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("CPU 사용률", systemImage: "cpu").font(.headline)
            Text(cpuPercent(memory.cpu?.busy)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Meter(fraction: memory.cpu?.busy, color: Ink.cpu)
            LabeledContent("사용자", value: cpuPercent(memory.cpu?.user))
            LabeledContent("시스템", value: cpuPercent(memory.cpu?.system))
            if let date = memory.cpuDate {
                Text(date.formatted(.dateTime.hour().minute().second()) + " 측정").font(.caption).foregroundStyle(.secondary)
            }
        }.monospacedDigit()
            .background(WindowVisibility { memory.display(.cpuMenu, visible: $0) })
            .onDisappear { memory.display(.cpuMenu, visible: false) }
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("저장 공간", systemImage: "internaldrive").font(.headline)
                Spacer()
                Button { model.refreshCapacity() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help("용량 새로 고침").accessibilityLabel("용량 새로 고침")
            }
            if let disk = model.disk {
                HStack(alignment: .firstTextBaseline) {
                    Text(diskText(disk.free) + " 여유").font(.system(size: 24, weight: .semibold)).monospacedDigit()
                    Spacer()
                    if let percent = disk.freePercent { Text("\(percent)%").font(.headline) }
                }
                Meter(fraction: Double(disk.free) / Double(disk.total), color: Ink.disk)
                LabeledContent("사용 중", value: DiskMenuValue.used.text(disk) + " · " + DiskMenuValue.percent.text(disk))
                LabeledContent("전체", value: diskText(disk.total))
                Text(dayTime(disk.date) + " 측정").font(.caption).foregroundStyle(.secondary)
            } else { Text("저장 공간 확인 불가") }
        }.monospacedDigit().onAppear { model.refreshCapacityIfStale() }
    }
}

@MainActor enum MenuVisibility {
    static func binding(_ metric: MenuMetric, model: HouseModel, memory: MemoryMonitor,
                        battery: BatteryMonitor, network: NetworkMonitor) -> Binding<Bool> {
        switch metric {
        case .dashboard: return Binding(get: { model.dashboardInserted }, set: { model.dashboardInserted = $0 })
        case .network: return Binding(get: { network.menuInserted }, set: { network.menuInserted = $0 })
        case .cpu: return Binding(get: { memory.cpuMenuInserted }, set: { memory.cpuMenuInserted = $0 })
        case .memory: return Binding(get: { memory.menuInserted }, set: { memory.menuInserted = $0 })
        case .disk: return Binding(get: { model.diskMenuInserted }, set: { model.diskMenuInserted = $0 })
        case .battery: return Binding(get: { battery.menuInserted }, set: { battery.menuInserted = $0 })
        }
    }

    /// Adds values to the integrated item, next to the ones it already shows, and switches it on.
    static func gather(_ metrics: [MenuMetric], hidingItems: Bool, model: HouseModel, memory: MemoryMonitor,
                       battery: BatteryMonitor, network: NetworkMonitor) {
        model.menuOptions.parts += metrics
        if !model.dashboardInserted {
            model.menuOptions.onlyHoldsParts = true
            model.dashboardInserted = true
        }
        for metric in metrics where hidingItems {
            binding(metric, model: model, memory: memory, battery: battery, network: network).wrappedValue = false
        }
    }

    /// Gives every gathered value its own item again, and hides the integrated item if gathering had switched it on.
    static func split(model: HouseModel, memory: MemoryMonitor, battery: BatteryMonitor, network: NetworkMonitor) {
        for metric in model.menuOptions.parts {
            binding(metric, model: model, memory: memory, battery: battery, network: network).wrappedValue = true
        }
        if model.menuOptions.onlyHoldsParts { model.dashboardInserted = false }
        model.menuOptions.parts = []
    }
}

/// How the item looks in the menu bar right now, on a strip that stands in for the bar.
struct MenuBarPreview: View {
    let metric: MenuMetric
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor
    var dimmed = false
    var body: some View {
        let output = MenuReadout(metric, model: model, memory: memory, battery: battery, network: network)
        HStack(spacing: 4) { output.label }
            .font(.system(size: 12.5)).lineLimit(1).fixedSize()
            .padding(.horizontal, 9).frame(height: 24)
            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            .opacity(dimmed ? 0.45 : 1).accessibilityLabel(metric.title + " 메뉴 막대 미리보기")
    }
}

/// Gathers several readings into the integrated item, or splits them back into their own items.
struct MenuGatherPanel: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor
    private var candidates: [MenuMetric] {
        MenuMetric.allCases.filter { $0 != .dashboard && ($0 != .battery || battery.hasBattery) }
    }
    private func shown(_ metric: MenuMetric) -> Binding<Bool> {
        MenuVisibility.binding(metric, model: model, memory: memory, battery: battery, network: network)
    }
    private func gather(_ metrics: [MenuMetric], hidingItems: Bool) {
        MenuVisibility.gather(metrics, hidingItems: hidingItems, model: model, memory: memory, battery: battery, network: network)
    }
    var body: some View {
        let parts = model.menuOptions.parts
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle("통합 항목", isOn: $model.dashboardInserted).labelsHidden().toggleStyle(.switch).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text("통합 항목").font(.callout.weight(.semibold))
                    Text(parts.isEmpty ? "아이콘과 메모리 압력" : "\(parts.count)개 값을 한 항목에 표시")
                        .font(.caption).foregroundStyle(.secondary)
                }.fixedSize()
                Spacer()
                if parts.isEmpty { MenuBarPreview(metric: .dashboard, model: model, dimmed: !model.dashboardInserted) }
            }
            // Several values make a wide item; give it its own line instead of squeezing the title.
            if !parts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    MenuBarPreview(metric: .dashboard, model: model, dimmed: !model.dashboardInserted)
                }
            }
            HStack(spacing: 5) {
                ForEach(candidates, id: \.self) { metric in
                    let on = parts.contains(metric)
                    Button {
                        if on { model.menuOptions.parts = parts.filter { $0 != metric } } else { gather([metric], hidingItems: false) }
                    } label: {
                        Label(metric.title, systemImage: on ? "checkmark" : metric.symbol)
                            .font(.caption.weight(.medium)).padding(.horizontal, 8).frame(height: 24)
                            .foregroundStyle(on ? Ink.paper : Ink.accent)
                            .background(on ? Ink.accent : Ink.active, in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        .help(on ? "통합 항목에서 빼기" : "통합 항목에 값 넣기")
                }
            }
            if parts.isEmpty {
                HStack {
                    Picker("아이콘", selection: $model.menuOptions[.dashboard]) {
                        ForEach(MenuMetric.dashboard.glyphs.filter { $0 != .none }, id: \.self) { Text($0.label).tag($0) }
                    }.fixedSize()
                    Toggle("메모리 압력 표시", isOn: Binding(get: { model.menuOptions.showsValue(.dashboard) },
                                                      set: { model.menuOptions.setValue($0, for: .dashboard) }))
                        .toggleStyle(.checkbox)
                }.controlSize(.small)
            } else {
                Picker("모양", selection: $model.menuOptions.partStyle) {
                    ForEach(MenuPartStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).controlSize(.small)
            }
            HStack {
                let separate = candidates.filter { shown($0).wrappedValue }
                Button("개별 항목을 하나로 모으기") {
                    gather(separate.isEmpty ? [.cpu, .memory] : separate, hidingItems: true)
                }.disabled(separate.isEmpty && !parts.isEmpty)
                    .help("켜져 있는 개별 항목을 숨기고 통합 항목에 값으로 넣습니다")
                Spacer()
                Button("다시 나누기") {
                    MenuVisibility.split(model: model, memory: memory, battery: battery, network: network)
                }.disabled(parts.isEmpty).help("통합 항목의 값을 각자의 항목으로 되돌립니다")
            }.buttonStyle(ActionStyle()).controlSize(.small)
        }.padding(12).panelStyle()
    }
}

/// The same menu bar controls on every status screen, with a link to every item in one place.
struct MenuItemCard: View {
    let metric: MenuMetric
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor
    @HouseState private var editing = false

    var body: some View {
        let shown = MenuVisibility.binding(metric, model: model, memory: memory, battery: battery, network: network)
        let visible = metric == .battery ? $battery.showPercentage : Binding(
            get: { model.menuOptions.showsValue(metric) },
            set: { model.menuOptions.setValue($0, for: metric) })
        let layout = Binding<MenuLayout>(get: {
            model.menuOptions.layout(metric, valueVisible: visible.wrappedValue)
        }, set: { choice in
            let glyph = model.menuOptions[metric]
            switch choice {
            case .value:
                visible.wrappedValue = true
                model.menuOptions[metric] = .none
            case .icon, .both:
                if glyph == .none || (choice == .icon && glyph == .gaugeValue) { model.menuOptions[metric] = .standard }
                visible.wrappedValue = choice == .both
            }
        })
        let icon = Binding<MenuGlyph>(get: {
            let glyph = model.menuOptions.glyph(metric, valueVisible: visible.wrappedValue)
            return glyph == .none ? .standard : glyph
        }, set: { model.menuOptions[metric] = $0 })
        let gathered = model.dashboardInserted && model.menuOptions.parts.contains(metric)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("메뉴 막대").font(.headline)
                Spacer()
                MenuBarPreview(metric: metric, model: model, dimmed: !shown.wrappedValue)
                Toggle("메뉴 막대에 표시", isOn: shown).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 10) {
                Picker("표시", selection: layout) {
                    ForEach(MenuLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 210)
                Picker("모양", selection: icon) {
                    ForEach(metric.glyphs.filter { $0 != .none }, id: \.self) { glyph in
                        Text(glyph.label(for: metric)).tag(glyph)
                    }
                }.fixedSize().disabled(layout.wrappedValue == .value)
                valuePicker
                Spacer()
            }.controlSize(.small).disabled(!shown.wrappedValue)
            HStack {
                Text(gathered ? "통합 항목에도 \(metric.title) 값이 표시됩니다." :
                        "여러 값을 한 항목에 모으거나 모든 항목을 한곳에서 바꿀 수 있습니다.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("모든 메뉴 막대 항목…") { editing = true }
                    .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Ink.accent)
                    .popover(isPresented: $editing) {
                        MenuBarControls(model: model, initialMetric: metric)
                            .padding(16).frame(width: 406).background(Ink.paper)
                    }
            }
        }.cardStyle()
    }

    @ViewBuilder private var valuePicker: some View {
        switch metric {
        case .memory:
            Picker("값", selection: $memory.menuValue) {
                ForEach(MemoryMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
        case .disk:
            Picker("값", selection: $model.menuOptions.diskValue) {
                ForEach(DiskMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
        case .network:
            Picker("값", selection: $model.menuOptions.networkValue) {
                ForEach(NetworkMenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
        default: EmptyView()
        }
    }
}
