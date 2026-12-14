import SwiftUI

struct WidgetEditor: View {
    @ObservedObject var model: HouseModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var network: NetworkMonitor
    @HouseState private var visible = false
    @HouseState private var presets = true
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
                Picker("스타일", selection: $presets) {
                    Text("추천 조합").tag(true)
                    Text("스킨").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 208)
                Spacer()
                Picker("효과", selection: $model.widget.decoration) {
                    ForEach(WidgetEffect.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(width: 145)
                Spacer()
                Text(style.skin.title + "  ·  " + style.displayName)
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            if presets {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 5), spacing: 5) {
                    ForEach(WidgetPreset.all) { preset in
                        let chosen = style.shows(preset) && style.skin == preset.skin
                        swatch(preset.skin, title: preset.id, icon: preset.layout == .instruments ? preset.content.icon : preset.layout.symbol,
                               selected: chosen) { model.widget.apply(preset) }
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 5) {
                    ForEach(WidgetSkin.allCases, id: \.self) { skin in
                        swatch(skin, title: skin.title, icon: nil, selected: skin == style.skin) { model.widget.skin = skin }
                    }
                }
            }
            HStack {
                Text("드래그해 옮기고 두 번 누르면 관련 화면이 열려요. 우클릭으로 정보와 레이아웃을 바꿀 수 있어요.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("완료") { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 780).background(Ink.paper).tint(Ink.accent)
            .background(WindowVisibility { visible = $0 })
            .onChange(of: visible && style.needsNetwork) { _, show in network.display(.widgetPreview, visible: show) }
            .onDisappear { network.display(.widgetPreview, visible: false) }
            .alert("선택한 위젯을 삭제할까요?", isPresented: Binding(get: { removing != nil },
                                                                   set: { if !$0 { removing = nil } }), presenting: removing) { id in
                Button("취소", role: .cancel) {}
                Button("삭제", role: .destructive) { model.widgetBoard.remove(id) }
            } message: { _ in Text("이 위젯의 설정과 위치가 삭제돼요. 측정 기록은 유지돼요.") }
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
            Text("2~4개를 고르세요. 선택한 순서로 배치하고 각 칸을 두 번 누르면 해당 화면이 열려요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        switch style.design {
        case .dials:
            return "왼쪽부터 CPU와 메모리 사용률, 디스크 여유 비율, 배터리 잔량이에요. 배터리가 없는 Mac에서는 세 개만 표시해요. 각 링을 두 번 누르면 해당 화면이 열려요."
        case .compare:
            return "최근 2분 동안 같은 눈금으로 그린 CPU와 메모리 사용률이에요. 포인터를 올리면 두 지표를 실제로 측정한 시각과 값을 확인할 수 있어요."
        case .columns:
            return "시간대별 막대에 포인터를 올려 값을 확인하세요. 마지막 막대는 최신값이에요. 측정하지 않은 시간은 비워 둬요."
        case .companion:
            return "친구의 말풍선으로 Mac 상태를 보고, 아래나 옆에 있는 차트로 수치 변화를 확인하세요."
        case .vitals:
            return "전체 CPU와 메모리 압력, 발열 단계, 스왑 사용량을 확인하세요. 위쪽을 두 번 누르면 Mac 진단이, 아래쪽을 두 번 누르면 활동 기록이 열려요."
        case .week:
            return "최근 7일 동안 관찰한 최고 메모리 압력과 발열 단계예요. 날짜 위에 포인터를 올려 상세 값을 확인하세요. 기록이 없으면 —로 표시해요. 두 번 누르면 주간 리포트가 열려요."
        case .history:
            if !style.compact && [.cpu, .memory].contains(style.content) {
                return "그래프 위에 포인터를 올려 값을 확인하세요. 기록이 쌓이면 평소 수치를 표시하고 그래프 범위 안에 점선을 그려요."
            }
            return (style.content == .summary ? "CPU 추이와 넓은 화면의 메모리 요약을 표시해요. " : "") +
                "그래프에 포인터를 올려 측정 시각과 값을 확인하세요."
        case .track where !style.usesDachsMotion: return "CPU 사용률에 따라 달려요. 동작 줄이기나 저전력 모드에서는 멈춰요."
        case .track: return style.movement == .day ? "숨을 고르고, 귀를 기울이고, 기지개를 켜며 쉬어요." : "아래 눈금은 CPU 사용률이에요. 저전력 모드와 동작 줄이기에서는 그림이 멈춰요."
        case .clock: return "24시간 시계 아래에 선택한 지표를 표시해요."
        case .gauges where style.content == .summary: return "바깥쪽부터 CPU, 메모리, 배터리 순서예요. 배터리가 없으면 여유 공간을 표시해요."
        case .gauges where style.content == .network: return "최근 2분간 양방향 최고 속도를 기준으로 바깥쪽에 다운로드, 안쪽에 업로드를 표시해요."
        default:
            switch style.content {
            case .summary: return "최근 CPU 변화와 주요 자원의 사용률을 함께 확인하세요."
            case .cpu: return "전체 CPU 사용률과 최근 변화를 표시해요."
            case .memory: return "메모리 압력과 사용량을 함께 확인하세요."
            case .disk: return "용량과 눈금은 남아 있는 저장 공간 기준이에요."
            case .network: return "다운로드는 위쪽, 업로드는 아래쪽에 같은 배율로 그려요."
            case .battery: return "내장 배터리 잔량과 macOS가 제공한 예상 시간을 표시해요."
            }
        }
    }

    private func swatch(_ skin: WidgetSkin, title: String, icon: String?, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        let p = skin.paint
        let edge = RoundedRectangle(cornerRadius: p.corner)
        return Button(action: action) {
            ZStack {
                skin.backdrop(scenic: true)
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
