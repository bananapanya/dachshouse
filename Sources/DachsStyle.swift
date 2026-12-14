import SwiftUI

struct HeaderArtwork: View {
    let style: DachsHeader
    let age: DachsAge
    let mood: DachsMood
    let height: CGFloat
    var icon = false

    var body: some View {
        Group {
            switch style {
            case .house:
                if icon { Image(nsImage: NSApplication.shared.applicationIconImage).resizable().scaledToFit() }
                else { HouseArt() }
            case .portrait: PoseArt(pose: .peek, height: height, age: age)
            case .mood: PoseArt(pose: mood.pose, height: height, age: age)
            case .delivery: PoseArt(pose: .retrieve, height: height, age: age)
            case .nap: PoseArt(pose: .sleep, height: height, age: age)
            case .runner: RunningDachs(age: age)
            }
        }.frame(height: height)
    }
}

struct DachsHeaderButton: View {
    @ObservedObject var model: HouseModel
    let size: CGFloat
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @HouseState private var editing = false

    var body: some View {
        Button { editing.toggle() } label: {
            HeaderArtwork(style: model.menuOptions.header, age: model.menuOptions.age,
                          mood: model.mood(memory: memory, battery: battery), height: size, icon: size <= 40)
                .frame(width: size <= 40 ? size : nil)
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .frame(width: size <= 40 ? size : nil, height: size)
        .buttonStyle(.plain).help("닥스의 성장과 헤더 꾸미기").accessibilityLabel("닥스의 성장과 헤더 꾸미기")
        .popover(isPresented: $editing) {
            DachsStyleEditor(model: model).padding(16).frame(width: 406).background(Ink.paper)
        }
    }
}

struct DachsStyleEditor: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("닥스의 성장", systemImage: "pawprint.fill").font(.headline)
            HStack(spacing: 6) {
                ForEach(DachsAge.allCases, id: \.self) { age in
                    tile(age.title, selected: model.menuOptions.age == age) {
                        model.menuOptions.age = age
                    } art: {
                        PoseArt(pose: .listen, height: age == .puppy ? 51 : (age == .young ? 59 : 66), age: age)
                            .frame(height: 66, alignment: .bottom)
                    }
                }
            }
            Text("고른 시기가 앱과 메뉴 막대, 위젯의 닥스에 적용돼요.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Label("앱 헤더", systemImage: "macwindow").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(DachsHeader.allCases, id: \.self) { style in
                    tile(style.title, selected: model.menuOptions.header == style) {
                        model.menuOptions.header = style
                    } art: {
                        HeaderArtwork(style: style, age: model.menuOptions.age,
                                      mood: model.mood(memory: memory, battery: battery), height: 49)
                    }
                }
            }
            Text("‘상태 닥스’는 Mac 상태에 맞춰 자세를 바꿔요. ‘달리기’는 CPU를 많이 쓸수록 빨라져요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tile<Art: View>(_ title: String, selected: Bool, select: @escaping () -> Void,
                                 @ViewBuilder art: () -> Art) -> some View {
        Button(action: select) {
            VStack(spacing: 6) {
                art()
                Text(title).font(.system(size: 11, weight: selected ? .bold : .medium))
            }.padding(.vertical, 9).frame(maxWidth: .infinity)
                .background(selected ? Ink.active : Ink.card, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Ink.accent : .clear, lineWidth: 1.6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
