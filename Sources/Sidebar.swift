import SwiftUI

struct Sidebar: View {
    @ObservedObject var model: HouseModel
    @ObservedObject private var updates = Updates.shared
    @HouseState private var hovered: Page?
    private var compact: Bool { model.compactSidebar }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !compact {
                    DachsHeaderButton(model: model, size: 30)
                    Text("DachsHouse").font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.9)
                    Spacer(minLength: 0)
                }
                Button { model.compactSidebar.toggle() } label: {
                    Image(systemName: "sidebar.left").frame(width: 24, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help((compact ? "사이드바 펼치기" : "사이드바 접기") + " (⌥⌘S)")
                    .accessibilityLabel(compact ? "사이드바 펼치기" : "사이드바 접기")
            }.frame(height: 54)
            GeometryReader { area in
                let headers: CGFloat = compact ? 14 : 25
                let room = area.size.height - headers * CGFloat(PageGroup.allCases.count)
                let height = min(35, max(26, floor(room / CGFloat(Page.allCases.count))))
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(PageGroup.allCases, id: \.self) { group in
                                Group {
                                    if compact { Divider() }
                                    else {
                                        Text(group.rawValue).font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(Ink.navText.opacity(0.72))
                                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
                                            .accessibilityAddTraits(.isHeader)
                                    }
                                }.frame(height: headers)
                                ForEach(group.pages) { page in
                                    row(page, height: height).id(page)
                                }
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                        .onChange(of: model.page, initial: true) { _, page in scroll.scrollTo(page) }
                }
            }
            if let version = updates.available {
                Button { updates.check() } label: {
                    Label("버전 \(version) 설치", systemImage: "arrow.down.circle.fill")
                        .font(.callout.bold()).foregroundStyle(Ink.clay)
                }.help("DachsHouse " + version + " 설치").padding(.vertical, 5)
            }
            if model.tidySettings.autoSort > 0 {
                Button {
                    model.tidyTab = .sort
                    model.switchPage(.tidy)
                } label: {
                    Label("자동 분류 켜짐", systemImage: "folder.badge.gearshape").font(.caption)
                }.help("폴더 자동 분류 설정").padding(.vertical, 4)
            }
            Divider()
            HStack {
                SettingsLink {
                    Label("설정", systemImage: "gearshape").frame(minWidth: 30, minHeight: 30)
                }.help("DachsHouse 설정 (⌘,)")
                if !compact {
                    Spacer()
                    Button { model.editingWidget = true } label: {
                        Label("위젯 편집", systemImage: "rectangle.grid.2x2").frame(minHeight: 30)
                    }.help("위젯 편집 (⇧⌥⌘W)")
                }
            }.font(.callout.weight(.medium)).padding(.horizontal, 8).frame(height: 48)
        }.buttonStyle(.plain).labelStyle(SidebarLabel(compact: compact))
            .padding(.horizontal, compact ? 7 : 10).frame(width: compact ? 54 : 184)
            .foregroundStyle(Ink.navText).background(Ink.side)
    }

    private func row(_ page: Page, height: CGFloat) -> some View {
        let selected = model.page == page
        return Button {
            if !selected { model.switchPage(page) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).frame(width: 20)
                if !compact {
                    Text(page.rawValue).lineLimit(1)
                    Spacer(minLength: 0)
                    if hovered == page {
                        Text(page.shortcutLabel).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.font(.system(size: 13, weight: selected ? .semibold : .regular))
                .padding(.horizontal, compact ? 0 : 9)
                .frame(maxWidth: .infinity).frame(height: height - 1)
                .background(Ink.navSelected.opacity(selected ? 1 : hovered == page ? 0.52 : 0),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.frame(height: height)
            .accessibilityLabel(page.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
            .help(page.rawValue + " (" + page.shortcutLabel + ")")
            .onHover { inside in
                if inside { hovered = page } else if hovered == page { hovered = nil }
            }
    }
}

private struct SidebarLabel: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}
