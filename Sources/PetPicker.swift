import SwiftUI

struct PetPreview: View {
    let pet: MenuPet
    let glyph: MenuGlyph
    let mood: DachsMood
    let age: DachsAge
    var color = true

    var body: some View {
        if glyph.runs {
            RunningDachs(age: age, color: glyph == .sprint, pet: pet)
        } else {
            Image(nsImage: PetArt.image(pet, pose: glyph.petPose(mood: mood), color: color, large: true, age: age))
                .renderingMode(color ? .original : .template)
                .resizable().scaledToFit().accessibilityLabel(pet.name)
        }
    }
}

struct PetGallery: View {
    let selected: MenuPet?
    var pose: PetPose = .face
    var color = true
    var age: DachsAge = .adult
    let choose: (MenuPet) -> Void
    @HouseState private var cats: Bool?

    var body: some View {
        let showCats = cats ?? selected?.isCat ?? false
        VStack(spacing: 9) {
            Picker("동물", selection: Binding(get: { showCats }, set: { cats = $0 })) {
                Text("강아지").tag(false)
                Text("고양이").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            VStack(spacing: 7) {
                if !showCats {
                    HStack(spacing: 7) {
                        tile(.longhairedDachshund, detail: "잉글리시 크림")
                        tile(.dachshund, detail: "초콜릿 탄")
                    }
                }
                let pets = MenuPet.allCases.filter { $0.isCat == showCats && !$0.isDachshund }
                let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: showCats ? 4 : 5)
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(pets, id: \.self) { pet in tile(pet) }
                }
            }
        }
    }

    private func tile(_ pet: MenuPet, detail: String? = nil) -> some View {
        let active = pet == selected
        let portrait = Image(nsImage: PetArt.image(pet, pose: pose, color: color, large: true, age: age))
            .renderingMode(color ? .original : .template).resizable().scaledToFit()
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button { choose(pet) } label: {
            Group {
                if let detail {
                    HStack(spacing: 8) {
                        portrait.frame(width: 68, height: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pet.name).font(.system(size: 13, weight: active ? .bold : .semibold))
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    VStack(spacing: 4) {
                        portrait.frame(height: pose == .run ? 30 : 39)
                            .frame(height: 39, alignment: .bottom)
                        Text(pet.name).font(.system(size: 11, weight: active ? .bold : .medium))
                            .minimumScaleFactor(0.83)
                    }.padding(.horizontal, 3)
                }
            }
            .lineLimit(1).frame(maxWidth: .infinity, minHeight: 68)
            .background(active ? Ink.active : Ink.card, in: shape)
            .overlay(shape.strokeBorder(active ? Ink.accent : .primary.opacity(0.08), lineWidth: active ? 1.6 : 0.7))
            .overlay(alignment: .topTrailing) {
                if active {
                    Image(systemName: "checkmark.circle.fill").font(.caption)
                        .foregroundStyle(Ink.accent).padding(5)
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(pet.name).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct MenuPetEditor: View {
    @ObservedObject var model: HouseModel
    @Binding var metric: MenuMetric
    @Binding var inserted: Bool
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor

    private var pet: MenuPet? { model.menuOptions.pet(for: metric) }
    private var glyph: MenuGlyph { model.menuOptions[metric] }
    private var inColor: Binding<Bool> {
        Binding(get: { model.menuOptions.petInColor(metric) },
                set: { model.menuOptions.setPetColor($0, for: metric) })
    }
    private var action: Binding<MenuGlyph> {
        Binding(get: { glyph.runs ? .runner : glyph }, set: { value in
            model.menuOptions[metric] = value.runs && inColor.wrappedValue ? .sprint : value
        })
    }

    var body: some View {
        let mood = model.mood(memory: memory, battery: battery)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("항목", selection: $metric) {
                    ForEach(MenuMetric.allCases, id: \.self) { item in
                        if item != .battery || battery.hasBattery { Text(item.title).tag(item) }
                    }
                }.frame(width: 132)
                Spacer()
                Toggle("메뉴 막대에 표시", isOn: $inserted).toggleStyle(.switch)
            }.controlSize(.small)
            HStack(spacing: 10) {
                if let pet {
                    PetPreview(pet: pet, glyph: glyph, mood: mood, age: model.menuOptions.age, color: inColor.wrappedValue)
                        .frame(width: 96, height: 54)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pet.name).font(.headline)
                            Spacer()
                            Button("기존 닥스") { model.menuOptions[metric] = .dachs }
                                .buttonStyle(.plain).foregroundStyle(Ink.accent).font(.caption)
                        }
                        HStack {
                            Picker("동작", selection: action) {
                                ForEach(metric.glyphs.filter { $0.supportsPet && $0 != .sprint }, id: \.self) { item in
                                    Text(item == .mood ? "상태 반응" : item.label).tag(item)
                                }
                            }.labelsHidden()
                            Picker("색상", selection: inColor) {
                                Text("단색").tag(false)
                                Text("컬러").tag(true)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 108)
                        }.controlSize(.small)
                    }
                } else {
                    Image(systemName: "pawprint.fill").font(.title).foregroundStyle(Ink.accent).frame(width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metric.title + " 아이콘 고르기").font(.headline)
                        Text("아래에서 친구를 고르고 동작을 바꿔 보세요.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 70, alignment: .leading).panelStyle()
            PetGallery(selected: pet, pose: pet == nil ? .face : glyph.petPose(mood: mood),
                       color: pet == nil || inColor.wrappedValue, age: model.menuOptions.age) { model.menuOptions.select($0, for: metric) }
                .id(metric)
            Text(hint(mood)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hint(_ mood: DachsMood) -> String {
        if !inserted { return "이 항목은 숨겨져 있어요. 위에서 ‘메뉴 막대에 표시’를 켜세요." }
        if pet != nil && glyph == .mood { return "현재 상태 · " + mood.title + "   Mac 상태에 맞춰 그림이 바뀌어요." }
        if glyph.runs { return "CPU 사용률에 따라 빨라져요. 동작 줄이기나 저전력 모드에서는 멈춰요." }
        return "항목마다 다른 동물을 고를 수 있어요. 선택하면 바로 적용돼요."
    }
}

struct WidgetPetButton: View {
    @Binding var selection: MenuPet?
    @HouseState private var picking = false

    var body: some View {
        Button { picking = true } label: {
            HStack(spacing: 5) {
                if let selection {
                    Image(nsImage: PetArt.image(selection))
                } else {
                    Image(systemName: "pawprint.fill")
                }
                Text(selection?.name ?? "기존 닥스")
                Image(systemName: "chevron.down").font(.caption2)
            }.lineLimit(1)
        }.help("강아지·고양이 선택").popover(isPresented: $picking) {
            VStack(spacing: 12) {
                HStack {
                    Text("강아지·고양이").font(.headline)
                    Spacer()
                    Button("기존 닥스") { selection = nil; picking = false }.controlSize(.small)
                }
                PetGallery(selected: selection) {
                    selection = $0
                    picking = false
                }
            }.padding(16).frame(width: 406).background(Ink.paper).tint(Ink.accent)
        }
    }
}
