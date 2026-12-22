import SwiftUI

struct WidgetEditor: View {
    @ObservedObject var model: HouseModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var network: NetworkMonitor
    @EnvironmentObject private var memory: MemoryMonitor
    @HouseState private var visible = false
    @Environment(\.colorScheme) private var scheme
    private enum Shelf { case presets, scenes, tones }
    @HouseState private var shelf = Shelf.presets
    @HouseState private var removing: String?
    private var style: WidgetOptions { model.widget }
    private var showsMascot: Bool {
        switch style.design {
        case .instruments: return !style.compact && [.summary, .battery].contains(style.content)
        case .mix, .history, .track, .vitals, .week, .dials, .columns, .compare: return false
        case .strip: return !style.compact && ![.summary, .network].contains(style.content)
        case .gauges: return style.content == .summary || (!style.compact && style.content != .network)
        case .classic, .clock, .companion: return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("닥스 위젯").font(.title2.bold())
                Picker("편집할 위젯", selection: $model.widgetBoard.selection) {
                    ForEach(Array(model.widgetBoard.items.enumerated()), id: \.element.id) { index, item in
                        Text("\(index + 1)  " + item.options.displayName + (item.options.enabled ? "" : " · 숨김")).tag(item.id)
                    }
                }.labelsHidden().frame(width: 190)
                Button { model.widgetBoard.add() } label: { Image(systemName: "plus") }
                    .help("새 위젯 추가").accessibilityLabel("새 위젯 추가")
                Menu {
                    Button("이 위젯 복제") { model.widgetBoard.add(copy: true) }
                    Button("화면에 다시 정렬") { model.arrangeWidgets.send() }
                    Divider()
                    Button("이 위젯 삭제…", role: .destructive) { removing = model.widgetBoard.selection }
                        .disabled(model.widgetBoard.items.count == 1)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).frame(width: 30).accessibilityLabel("위젯 관리")
                Spacer()
                Toggle("항상 위에 표시", isOn: $model.widget.floating)
                Toggle("위젯 표시", isOn: $model.widget.enabled).toggleStyle(.switch)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(WidgetLayout.allCases, id: \.self) { layout in
                    let active = style.design == layout
                    Button { model.widget.design = layout } label: {
                        Label(layout.title, systemImage: layout.symbol).font(.callout.weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .foregroundStyle(active ? Ink.paper : Ink.navText)
                            .background(active ? Ink.accent : Ink.active, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            HStack(spacing: 22) {
                WidgetCard(model: model).shadow(color: .black.opacity(0.15), radius: 7, y: 4)
                    .frame(width: 386, height: 210)
                    .background(Ink.side.opacity(0.56), in: RoundedRectangle(cornerRadius: 19))
                options.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Picker("스타일", selection: $shelf) {
                    Text("추천 조합").tag(Shelf.presets)
                    Text("스킨").tag(Shelf.scenes)
                    Text("테마 색").tag(Shelf.tones)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 280)
                Spacer()
                Picker("효과", selection: $model.widget.decoration) {
                    ForEach(WidgetEffect.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(width: 145)
                Spacer()
                Text(style.skin.title + "  ·  " + style.displayName)
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            if shelf == .presets {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 5) {
                    ForEach(WidgetPreset.all) { preset in
                        let chosen = style.shows(preset) && style.skin == preset.skin
                        swatch(preset.skin, title: preset.id, icon: preset.layout == .instruments ? preset.content.icon : preset.layout.symbol,
                               selected: chosen) { model.widget.apply(preset) }
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 5) {
                    ForEach(shelf == .tones ? WidgetSkin.tones : WidgetSkin.scenes, id: \.self) { skin in
                        swatch(skin, title: skin.title, icon: nil, selected: skin == style.skin) { model.widget.skin = skin }
                    }
                }
            }
            HStack {
                Text("드래그로 이동 · 이중 클릭으로 열기 · 우클릭으로 설정")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("완료") { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 780).background(Ink.paper).tint(Ink.accent)
            .background(WindowVisibility { visible = $0 })
            .onChange(of: visible && style.needsNetwork) { _, show in network.display(.widgetPreview, visible: show) }
            .onChange(of: visible && style.design != .week) { _, show in memory.display(.widgetPreview, visible: show) }
            .onDisappear {
                network.display(.widgetPreview, visible: false)
                memory.display(.widgetPreview, visible: false)
            }
            .alert("선택한 위젯을 삭제할까요?", isPresented: Binding(get: { removing != nil },
                                                                   set: { if !$0 { removing = nil } }), presenting: removing) { id in
                Button("취소", role: .cancel) {}
                Button("삭제", role: .destructive) { model.widgetBoard.remove(id) }
            } message: { _ in Text("설정과 위치만 삭제합니다. 측정 기록은 유지됩니다.") }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("크기", selection: $model.widget.compact) {
                Text("작게").tag(true)
                Text("넓게").tag(false)
            }.labelsHidden().pickerStyle(.segmented)
            if style.design == .mix {
                mixOptions
            } else if !style.design.usesContent {
                Divider()
                Label(style.design.title, systemImage: style.design.symbol)
                    .font(.headline)
                Text(hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("정보", selection: $model.widget.content) {
                    ForEach(WidgetContent.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Divider()
                if showsMascot || style.design == .track {
                    HStack {
                        if showsMascot {
                            Toggle("캐릭터 표시", isOn: Binding(get: { style.hideMascot != true },
                                                           set: { model.widget.hideMascot = !$0 }))
                        } else {
                            Text("캐릭터")
                        }
                        Spacer()
                        if style.hideMascot != true || style.design == .track {
                            WidgetPetButton(selection: $model.widget.pet)
                        }
                    }
                    if style.hideMascot != true || style.design == .track { petOptions }
                }
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(height: 210)
    }

    @ViewBuilder private var petOptions: some View {
        if style.pet == nil || style.usesDachsMotion {
            if style.design == .track {
                HStack {
                    Picker("동작", selection: Binding(get: { style.movement ?? .run }, set: { model.widget.movement = $0 })) {
                        ForEach(WidgetMovement.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("단색", isOn: Binding(get: { style.monochromeDachs == true },
                                               set: { model.widget.monochromeDachs = $0 }))
                        .toggleStyle(.checkbox).fixedSize()
                }
            }
            Picker("성장", selection: $model.widget.age) {
                Text("앱과 같이 · " + model.menuOptions.age.title).tag(DachsAge?.none)
                ForEach(DachsAge.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            if showsMascot {
                Picker("포즈", selection: $model.widget.fixedPose) {
                    Text("상태에 맞게").tag(Pose?.none)
                    ForEach(Pose.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            }
        } else if showsMascot {
            Picker("표정", selection: $model.widget.petPose) {
                Text("상태에 맞게").tag(PetPose?.none)
                Text("얼굴").tag(Optional(PetPose.face))
                Text("빼꼼").tag(Optional(PetPose.peek))
                Text("낮잠").tag(Optional(PetPose.nap))
            }
        }
    }

    private var mixOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("표시할 항목  \(style.metrics.count) / 4").font(.callout.bold())
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(WidgetContent.allCases.filter { $0 != .summary }, id: \.self) { metric in
                    let index = style.metrics.firstIndex(of: metric)
                    Button { model.widget.toggle(metric) } label: {
                        HStack {
                            Label(metric.label, systemImage: metric.icon)
                            Spacer()
                            Image(systemName: index.map { "\($0+1).circle.fill" } ?? "plus.circle")
                        }.padding(.horizontal, 9).frame(height: 28)
                            .background(index == nil ? Ink.card : Ink.active, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(index == nil ? style.metrics.count >= 4 : style.metrics.count <= 2)
                    .accessibilityAddTraits(index == nil ? [] : .isSelected)
                }
                Button {
                    let items = style.metrics
                    model.widget.channels = Array(items.dropFirst()) + [items[0]]
                } label: { Label("순서 회전", systemImage: "arrow.triangle.2.circlepath") }
            }.font(.callout)
            Text("2~4개 선택 · 선택 순서대로 배치")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        switch style.design {
        case .dials: return "왼쪽부터 CPU, 메모리, 여유 공간, 배터리 순서입니다."
        case .compare: return "최근 2분간 CPU와 메모리 사용률 · 같은 눈금으로 비교"
        case .columns: return "마지막 막대는 최신값, 빈칸은 측정 기록이 없는 시간입니다."
        case .companion: return "말풍선은 Mac 상태, 그래프는 선택한 지표의 변화입니다."
        case .vitals: return "위쪽을 이중 클릭하면 Mac 진단, 아래쪽은 활동 기록이 열립니다."
        case .week: return "최근 7일간 일별 최고 메모리 압력과 발열 단계"
        case .history: return "그래프에 포인터를 올리면 측정 시각과 값이 표시됩니다."
        case .track:
            switch style.usesDachsMotion ? style.movement ?? .run : .run {
            case .run: return "CPU 사용률에 따라 달리기 속도가 바뀝니다."
            case .day: return "시간에 따라 자세가 바뀝니다."
            case .rest, .stretch, .listen: return "CPU 사용률과 관계없이 같은 동작을 반복합니다."
            }
        case .clock: return "24시간 시계와 선택한 지표"
        case .gauges where style.content == .summary: return "바깥쪽부터 CPU, 메모리, 배터리 순서입니다. 배터리가 없으면 여유 공간을 표시합니다."
        case .gauges where style.content == .network: return "바깥쪽은 다운로드, 안쪽은 업로드 · 최근 2분 최고 속도 기준"
        default:
            switch style.content {
            case .summary: return "CPU, 메모리, 여유 공간, 배터리"
            case .cpu: return "전체 코어 기준 CPU 사용률"
            case .memory: return "메모리 압력과 사용량"
            case .disk: return "남은 저장 공간 기준"
            case .network: return "위쪽은 다운로드, 아래쪽은 업로드"
            case .battery: return "배터리 잔량과 macOS 예상 시간"
            }
        }
    }

    private func swatch(_ skin: WidgetSkin, title: String, icon: String?, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        let shown = skin.resolved(night: scheme == .dark)
        let p = shown.paint
        let edge = RoundedRectangle(cornerRadius: p.corner)
        return Button(action: action) {
            ZStack {
                shown.backdrop(scenic: true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if let icon { Image(systemName: icon) }
                        Text(title).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 1)
                        if selected { Image(systemName: "checkmark.circle.fill") }
                    }.font(.system(size: 12, weight: .bold)).foregroundStyle(p.ink)
                    HStack(spacing: 4) {
                        if icon != nil {
                            Text(skin.title).font(.system(size: 10, weight: .medium)).foregroundStyle(p.ink)
                        } else {
                            ForEach(Array([p.primary, p.secondary, p.tertiary].enumerated()), id: \.offset) { _, color in
                                Capsule().fill(color).frame(width: 16, height: 5)
                            }
                        }
                    }.frame(height: 12)
                }.padding(.horizontal, 10)
            }.frame(height: 41).clipShape(edge)
                .overlay(edge.strokeBorder(selected ? Ink.accent : p.ink.opacity(0.15), lineWidth: selected ? 2 : 0.7))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
