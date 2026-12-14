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
    static func pose(_ pose: Pose, age: DachsAge) -> Image {
        let key = (age.rawValue + "-" + pose.rawValue) as NSString
        if let hit = cache.object(forKey: key) { return Image(nsImage: hit) }
        guard let image = DachsArt.image(pose, age: age)?.copy() as? NSImage,
              image.size.height > 0, image.size.width > 0 else { return Image(systemName: "pawprint.fill") }
        let scale = min(30 / image.size.width, 18 / image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        cache.setObject(image, forKey: key)
        return Image(nsImage: image)
    }

    static let house: Image = {
        guard let icon = Bundle.main.url(forResource: "DachsHouse", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
        else { return Image(systemName: "house.fill") }
        icon.size = NSSize(width: 21, height: 21)
        return Image(nsImage: icon)
    }()
}

struct MenuReadout {
    let metric: MenuMetric
    let image: Image?
    let pet: MenuPet?
    let text: String?

    @MainActor init(_ metric: MenuMetric, model: HouseModel, memory: MemoryMonitor, battery: BatteryMonitor, network: NetworkMonitor) {
        self.metric = metric
        let visible = metric == .battery ? battery.showPercentage : model.menuOptions.showsValue(metric)
        let glyph = model.menuOptions.glyph(metric, valueVisible: visible)
        let age = model.menuOptions.age
        pet = model.menuOptions.pet(for: metric)
        switch glyph {
        case .standard:
            let symbol = metric == .battery ? battery.reading?.symbol ?? "questionmark.circle" : metric.symbol
            image = Image(systemName: symbol)
        case .dachs:
            let poses: [MenuMetric: Pose] = [.cpu: .listen, .memory: .retrieve, .disk: .sniff, .battery: .peek, .network: .stretch]
            image = poses[metric].map { DachsStatusArt.pose($0, age: age) } ?? DachsStatusArt.house
        case .face, .mood, .portrait, .nap:
            let mood = glyph == .mood ? model.mood(memory: memory, battery: battery) : .calm
            if let pet {
                let color = model.menuOptions.petInColor(metric)
                image = Image(nsImage: PetArt.image(pet, pose: glyph.petPose(mood: mood), color: color, age: age))
                    .renderingMode(color ? .original : .template)
            } else {
                let pose = glyph == .mood ? mood.pose : (glyph == .portrait ? .peek : .sleep)
                image = DachsStatusArt.pose(pose, age: age)
            }
        case .runner, .sprint:
            image = Image(nsImage: DachsRunner.image(age: age, color: glyph == .sprint, frame: 0, pet: pet))
                .renderingMode(glyph == .sprint ? .original : .template)
        case .heart:
            image = Image(systemName: "heart.fill")
        case .paw:
            image = Image(systemName: "pawprint.fill")
        case .chart:
            let bars = metric == .cpu ? memory.cpuSamples : model.menuOptions.networkValue.bars(network.history)
            image = bars.isEmpty ? Image(systemName: metric.symbol) : Image(nsImage: DachsStatusArt.chart(bars))
        case .none:
            image = nil
        }
        let value: String
        switch metric {
        case .dashboard: value = memory.reading?.pressure.label ?? "—"
        case .network: value = model.menuOptions.networkValue.text(network.history.rate)
        case .cpu: value = cpuPercent(memory.cpu?.busy)
        case .memory: value = memory.menuValue.text(memory.reading)
        case .disk: value = model.menuOptions.diskValue.text(model.disk)
        case .battery: value = battery.reading?.levelText ?? "—"
        }
        text = visible ? value : nil
    }

    @ViewBuilder var label: some View {
        if let image { image.accessibilityLabel(metric.title + (pet.map { " · " + $0.name } ?? "")) }
        if let text { Text(text).monospacedDigit() }
    }
}

struct MenuBarControls: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var network: NetworkMonitor
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor

    var initialMetric: MenuMetric = .dashboard
    private enum Tab { case outputs, pets, styling }
    @HouseState private var tab = Tab.outputs
    @HouseState private var target: MenuMetric?
    private var metric: MenuMetric { target ?? initialMetric }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("표시 설정", selection: $tab) {
                Text("메뉴 막대").tag(Tab.outputs)
                Text("강아지·고양이").tag(Tab.pets)
                Text("닥스와 헤더").tag(Tab.styling)
            }.labelsHidden().pickerStyle(.segmented)
            switch tab {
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
            VStack(spacing: 0) {
                ForEach(MenuMetric.allCases, id: \.self) { metric in
                    if metric != .dashboard { Divider() }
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
            Text("미리보기를 누르면 항목마다 강아지나 고양이를 고를 수 있어요. 달리기는 CPU 사용률에 따라 빨라져요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.menuOptions[.network] == .chart {
                Text("네트워크 그래프는 최근 12회 중 최고 속도를 기준으로 그려요. 양방향을 고르면 두 속도를 더해요.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("모두 숨겨도 내 Mac이나 설정(⌘,)에서 다시 켤 수 있어요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.tint(Ink.accent)
    }

    private func visibility(_ metric: MenuMetric) -> Binding<Bool> {
        switch metric {
        case .dashboard: return $model.dashboardInserted
        case .network: return $network.menuInserted
        case .cpu: return $memory.cpuMenuInserted
        case .memory: return $memory.menuInserted
        case .disk: return $model.diskMenuInserted
        case .battery: return $battery.menuInserted
        }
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
                    tab = .pets
                } label: {
                    HStack(spacing: 4) { output.label }
                        .font(.callout).lineLimit(1).minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                        .opacity(enabled.wrappedValue ? 1 : 0.55)
                }.buttonStyle(.plain).help(metric.title + " 강아지·고양이 선택")
                Picker(metric.title + " 아이콘", selection: glyph) {
                    ForEach(metric.glyphs, id: \.self) { item in
                        Text(item == .mood && output.pet != nil ? "상태 반응" : item.label).tag(item)
                    }
                }.labelsHidden().frame(width: 98)
                Toggle("값", isOn: value).toggleStyle(.checkbox).disabled(glyph.wrappedValue == .none)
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
                case .battery: BatteryMenu()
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

    private var openLabel: String {
        switch metric {
        case .dashboard, .cpu: return "내 Mac 열기"
        case .network: return "네트워크 열기"
        case .memory: return "메모리 관리 열기"
        case .disk: return "저장 공간 열기"
        case .battery: return "배터리 관리 열기"
        }
    }

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("CPU 사용률", systemImage: "cpu").font(.headline)
            Text(cpuPercent(memory.cpu?.busy)).font(.system(size: 28, weight: .bold, design: .rounded))
            Meter(fraction: memory.cpu?.busy, color: Ink.accent)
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
                Text(diskText(disk.free) + " 여유").font(.system(size: 24, weight: .bold, design: .rounded))
                Meter(fraction: 1 - Double(disk.free) / Double(disk.total), color: Ink.colors[2])
                LabeledContent("사용 중", value: DiskMenuValue.used.text(disk))
                LabeledContent("전체", value: diskText(disk.total))
                Text(dayTime(disk.date) + " 측정").font(.caption).foregroundStyle(.secondary)
            } else { Text("저장 공간 확인 불가") }
        }.monospacedDigit().onAppear { model.refreshCapacityIfStale() }
    }
}
