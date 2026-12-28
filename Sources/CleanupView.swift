import AppKit
import SwiftUI

struct AppLogo: View {
    let url: URL
    let size: CGFloat
    private static let cache = NSCache<NSString, NSImage>()
    var icon: NSImage {
        let key = url.path as NSString
        if let image = Self.cache.object(forKey: key) { return image }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        Self.cache.setObject(image, forKey: key)
        return image
    }
    var body: some View { Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size) }
}
enum AppScope: String, CaseIterable {
    case installed = "설치됨", stray = "설치 안 됨", duplicate = "중복", web = "웹 바로가기", system = "macOS 기본"
    @MainActor func members(_ model: HouseModel) -> [MacApp] {
        switch self {
        case .installed: return model.apps.filter { $0.placement == .installed }
        case .stray: return model.apps.filter { $0.placement.stray }
        case .web: return model.apps.filter { $0.placement == .web }
        case .system: return model.apps.filter { $0.placement == .system }
        case .duplicate:
            let counts = Dictionary(grouping: model.apps.filter { $0.placement != .system }, by: \.bundleKey)
            return model.apps.filter { $0.placement != .system && (counts[$0.bundleKey]?.count ?? 0) > 1 }
        }
    }
}
struct AppsView: View {
    @ObservedObject var model: HouseModel
    @HouseState private var query = ""
    @HouseState private var sortSize = false
    @HouseState private var status = "전체"
    @HouseState private var channel: Channel?
    @HouseState private var place: Placement?
    @HouseState private var scope = AppScope.installed
    @AppStorage("appListWidth") private var listWidth = 270.0
    private var bulk: Bool { scope == .stray || scope == .duplicate }
    /// The location picked, while a copy is still there. Once the last one is moved away the rest come back.
    private func kept(_ members: [MacApp]) -> Placement? { members.contains { $0.placement == place } ? place : nil }
    var filtered: [MacApp] {
        let members = scope.members(model), place = kept(members)
        let matches = members.filter { app in
            (channel == nil || app.source.channel == channel) && (place == nil || app.placement == place) &&
            (query.isEmpty || (app.name + app.bundle).localizedCaseInsensitiveContains(query)) &&
            (status == "전체" || (status == "실행 중" ? model.isRunning(app) : !app.protected))
        }
        if sortSize { return matches.sorted { (model.appSizes[$0.id]?.bytes ?? -1) > (model.appSizes[$1.id]?.bytes ?? -1) } }
        return matches
    }
    var body: some View {
        let filtered = self.filtered // Worked out once. The page redraws for every batch of sizes.
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: Page.apps.rawValue)
                Spacer()
                AddFolderButton(title: "검색 폴더 추가", disabled: model.moving, added: model.appFolders, remove: model.removeAppFolder) { model.pickFolder(appRoot: true) }
                RefreshButton(busy: model.inventoryBusy, disabled: model.moving) { model.discover() }
            }.padding(.horizontal, 24).padding(.top, 22)
            Picker("설치 상태", selection: $scope) {
                ForEach(AppScope.allCases, id: \.self) { s in Text("\(s.rawValue) \(s.members(model).count)").tag(s) }
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 24)
                .onChange(of: scope) { _, _ in channel = nil; place = nil; model.checkedApps.removeAll() }
            let inScope = scope.members(model), shown = kept(inScope)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { channel = nil; place = nil } label: {
                        SourcePill(label: "전체", icon: "square.grid.2x2", active: channel == nil && shown == nil, count: inScope.count)
                    }.buttonStyle(.plain)
                    // Where a copy sits says more than who signed it: build output can go, a download may be waiting to be installed.
                    ForEach(scope == .stray ? [Placement.build, .loose].filter { p in inScope.contains { $0.placement == p } } : [], id: \.self) { kind in
                        Button { place = kind } label: {
                            SourcePill(label: kind.rawValue, icon: kind.icon, active: shown == kind, count: inScope.filter { $0.placement == kind }.count)
                        }.buttonStyle(.plain)
                    }
                    ForEach(scope == .stray ? [] : Channel.allCases.filter { c in inScope.contains { $0.source.channel == c } }, id: \.self) { source in
                        Button { channel = source } label: {
                            SourcePill(label: source.rawValue, icon: source.icon, active: channel == source,
                                       count: inScope.filter { $0.source.channel == source }.count)
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(.horizontal, 24)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    ListSearch(placeholder: "앱 이름 또는 번들 ID", text: $query)
                    HStack {
                        Picker("상태", selection: $status) { ForEach(["전체","실행 중","관리 가능"], id: \.self) { Text($0) } }
                            .labelsHidden().fixedSize()
                        Spacer()
                        Button { sortSize.toggle() } label: { Label(sortSize ? "용량순" : "이름순", systemImage: "arrow.up.arrow.down") }
                            .buttonStyle(.plain).font(.caption)
                    }
                    HStack {
                        Text("\(filtered.count)개 앱").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if bulk {
                            Button("모두 선택/해제") { model.toggleApps(filtered) }.buttonStyle(.plain).font(.caption)
                                .foregroundStyle(Ink.accent).disabled(model.moving || !filtered.contains { model.appLock($0) == nil })
                        }
                    }
                    if model.inventoryBusy { ProgressView().controlSize(.small) }
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filtered) { app in
                                HStack(spacing: 4) {
                                if bulk {
                                    let lock = model.appLock(app)
                                    Toggle("", isOn: Binding(get: { model.checkedApps.contains(app.id) }, set: { on in
                                        if on { model.checkedApps.insert(app.id) } else { model.checkedApps.remove(app.id) }
                                    })).labelsHidden().toggleStyle(.checkbox).disabled(lock != nil || model.moving)
                                        .help(lock ?? "선택").accessibilityLabel(app.name + " 선택").padding(.leading, 5)
                                }
                                Button { model.selectApp(app.id) } label: {
                                    HStack(spacing: 8) {
                                        AppLogo(url: app.url, size: 30)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.name).lineLimit(1).font(.system(size: 12, weight: .medium))
                                            Text((app.placement == .installed ? app.source.channel.rawValue : app.placement.rawValue) + "  ·  " + (model.appSizes[app.id]?.text ?? "계산 중"))
                                                .lineLimit(1).font(.system(size: 10)).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 1)
                                        if model.repeatedBundles.contains(app.bundleKey) { Image(systemName: "square.on.square").font(.caption2).foregroundStyle(Ink.clay).help("같은 앱이 여러 개 있음") }
                                        if model.isRunning(app) { Circle().fill(Ink.accent).frame(width: 6, height: 6).help("실행 중") }
                                    }.padding(7).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                }
                                    .background(model.appID == app.id ? Ink.active : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                    if bulk { BulkAppBar(model: model, visible: filtered) }
                }.padding(11).frame(width: listWidth)
                SplitHandle(width: $listWidth, range: 220...440, standard: 270).zIndex(1)
                if let app = model.currentApp {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            AppLogo(url: app.url, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name).font(.title3.bold()).lineLimit(1)
                                Text("v" + app.version + "  ·  " + (model.isRunning(app) ? "실행 중" : "종료됨") + "  ·  " + (model.appSizes[app.id]?.text ?? "용량 계산 중"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { model.appFocus = AppFocus(app) } label: { Image(systemName: "chart.bar.xaxis") }
                                .help("메모리와 디스크 사용량 보기").accessibilityLabel("앱 사용량 보기")
                            Button { reveal(app.url) } label: { Image(systemName: "folder") }.help("앱 위치 보기").accessibilityLabel("앱 위치 보기")
                        }
                        Text(app.bundle + "\n" + shortPath(app.url)).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                        if let date = app.modified { Text("수정 " + dayTime(date)).font(.caption).foregroundStyle(.secondary) }
                        PlacementInfo(app: app, model: model)
                        if !app.placement.stray && app.placement != .web { SourceInfo(app: app, model: model) }
                        if app.protected {
                            EmptyBlock(icon: "lock", title: "보호된 앱", message: "시스템 앱, 링크로 설치한 앱, DachsHouse는 제거할 수 없습니다.")
                            Spacer()
                        } else {
                            if model.isRunning(app) {
                                HStack {
                                    Text("정리하려면 이 앱을 먼저 종료하세요.").font(.caption).foregroundStyle(Ink.clay)
                                    Spacer()
                                    AppQuitButton(app: app).id(app.id)
                                }
                            }
                            RowsPanel(model: model, mode: .apps)
                        }
                    }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else { EmptyBlock(icon: "app", title: "앱을 선택하세요", message: "다른 위치의 앱은 검색 폴더를 추가하세요.") }
            }.panelStyle().padding(.horizontal, 24).padding(.bottom, 18)
        }
        // Typing a name passes through other apps on the way. Wait for a pause before reading the files of one of them.
        .task(id: filtered.map(\.id)) {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            let ids = filtered.map(\.id)
            if let first = ids.first {
                if !ids.contains(model.appID ?? "") { model.selectApp(first) }
            } else if model.appID != nil {
                model.appID = nil
                model.reloadCandidates()
            }
        }
    }
}

/// Bundles of the checked apps go to the Trash together; their data stays because another copy may use it.
struct BulkAppBar: View {
    @ObservedObject var model: HouseModel
    let visible: [MacApp]
    var body: some View {
        let chosen = model.apps.filter { model.checkedApps.contains($0.id) }
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("\(chosen.count)개 선택 · " + Usage.totalText(chosen.map { model.appSizes[$0.id] }))
                .font(.caption.monospacedDigit())
            let hidden = model.checkedApps.subtracting(visible.map(\.id)).count
            if hidden > 0 {
                HStack {
                    Text("숨겨진 앱 \(hidden)개 포함").foregroundStyle(Ink.clay)
                    Button("선택 해제") { model.checkedApps.removeAll() }.controlSize(.small)
                }.font(.caption)
            }
            Text("앱 본체만 이동 · 설정과 데이터 유지").font(.system(size: 10)).foregroundStyle(.secondary)
            Button { model.reviewApps() } label: { Label("이동할 앱 확인…", systemImage: "trash").frame(maxWidth: .infinity) }
                .buttonStyle(ActionStyle(primary: true)).disabled(chosen.isEmpty || model.moving)
        }
    }
}
/// A divider that resizes the column on its left. Double-click restores the standard width.
struct SplitHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    let standard: Double
    @HouseState private var origin: Double?
    @HouseState private var hovering = false
    var body: some View {
        Divider().overlay {
            Color.clear.frame(width: 10).contentShape(Rectangle())
                .onHover { inside in
                    guard inside != hovering else { return }
                    hovering = inside
                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = origin ?? width
                        origin = start
                        width = min(max(start + drag.translation.width, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in origin = nil })
                .onTapGesture(count: 2) { width = standard }
                .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
        }
        .accessibilityElement().accessibilityLabel("목록 너비 조절")
        .accessibilityAdjustableAction { step in
            width = min(max(width + (step == .increment ? 20 : -20), range.lowerBound), range.upperBound)
        }
    }
}

struct CleanupPage: View {
    @ObservedObject var model: HouseModel
    @HouseState private var showStorage = false
    /// Measured by the build scan, listed apart from what this app can move to the Trash.
    private var storage: ToolStorage? {
        guard model.page == .dev, !initial, let found = model.toolStorage, !found.isEmpty else { return nil }
        return found
    }
    private var permissions: Bool { model.page == .remains && model.remainsTab == .permissions }
    private var initial: Bool { model.page == .dev && model.scannedAt[.dev] == nil && !model.loading }
    private var subtitle: String? {
        switch model.page {
        case .dev: return initial || (showStorage && storage != nil) ? nil : "10MB 이상인 항목"
        case .agents: return "이 Mac에 저장된 대화 기록, 로그, 캐시"
        default: return permissions ? "삭제한 앱의 접근 권한" : "삭제한 앱의 파일로 추정되는 항목"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: model.page.rawValue, subtitle: subtitle)
                Spacer()
                if model.page == .dev {
                    AddFolderButton(title: "프로젝트 폴더 추가", disabled: model.moving || model.loading,
                                    added: model.projectFolders, remove: model.removeProjectFolder) { model.pickFolder(projectRoot: true) }
                }
                if !permissions, let date = model.scannedAt[model.page] { Text("검사 " + dayTime(date)).font(.caption).foregroundStyle(.secondary) }
                RefreshButton(title: initial ? "검사 시작" : "다시 검사", busy: permissions ? model.permissionsBusy : model.loading,
                              disabled: model.moving, primary: initial) {
                    if permissions { model.refreshPermissions() } else { model.reloadCandidates() }
                }
            }
            if let storage {
                Picker("보기", selection: $showStorage) {
                    Text("정리할 항목").tag(false)
                    Text("시뮬레이터·모델  " + (model.loading ? "…" : storage.total.text)).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if initial {
                EmptyBlock(icon: "hammer", title: "빌드 결과, 의존성, 캐시 검사",
                           message: "프로젝트 폴더에서 10MB 이상인 항목을 찾고, iOS 시뮬레이터와 Ollama 모델의 용량을 잽니다.", pose: .listen)
                    .frame(maxHeight: .infinity).panelStyle()
            } else if model.page != .remains && !(showStorage && storage != nil) {
                HStack(spacing: 10) {
                    ForEach(model.page == .dev ? [Kind.build, .deps, .cache] : [.cache, .log, .history], id: \.self) { k in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(k.rawValue, systemImage: k.symbol).font(.caption).foregroundStyle(.secondary)
                            Text(model.loading ? "…" : model.scannedAt[model.page] == nil ? "–" : model.candidates.filter { $0.kind == k }.sizeText)
                                .font(.system(size: 22, weight: .semibold))
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
                    }
                }
            }
            if model.page == .remains {
                Picker("종류", selection: $model.remainsTab) {
                    ForEach(RemainsTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if permissions { PermissionsPanel(model: model).padding(14).panelStyle() }
            else if showStorage, let storage {
                Group {
                    if model.loading { SniffingProgress(text: "용량 측정 중…") } else { ToolStoragePanel(storage: storage) }
                }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
            }
            else if !initial { RowsPanel(model: model, mode: model.page).padding(14).panelStyle() }
        }.padding(24)
    }
}
struct CandidateRow: View {
    @ObservedObject var model: HouseModel
    let row: Candidate
    let mode: Page
    var body: some View {
        HStack(spacing: 9) {
            Toggle("", isOn: Binding(get: { model.checked.contains(row.id) }, set: { _ in model.toggle(row) }))
                .labelsHidden().toggleStyle(.checkbox).disabled(!model.eligible(row))
                .accessibilityLabel(row.title + " 선택")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.kind.rawValue).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(row.kind == .history || row.kind == .data ? Ink.clay : Ink.accent)
                    Text(row.title).lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
                }
                Text(shortPath(row.url)).font(.system(size: 10, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.url.path)
                if mode != .apps {
                    Text(row.owner + "  ·  " + dayTime(row.date) + (row.reason.map { "  ·  " + $0 } ?? "")).font(.system(size: 10))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.reason ?? "")
                }
            }
            Spacer(minLength: 4)
            if let reason = model.lockReason(row) { Label(reason, systemImage: "lock.fill").font(.caption2).foregroundStyle(.secondary) }
            else if let doubt = row.doubt { Label(doubt, systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(Ink.clay) }
            Text(row.size.text).font(.caption.monospacedDigit()).lineLimit(1)
            RevealButton(url: row.url)
        }.padding(.vertical, 8).contentShape(Rectangle()).contextMenu {
            Button("Finder에서 보기") { reveal(row.url) }
            Button("폴더 열기") { showFolder(row.url) }
        }
    }
}
struct GroupHeader: View {
    @ObservedObject var model: HouseModel
    let group: CandidateGroup
    let mode: Page
    let open: Bool
    let toggleOpen: () -> Void
    var body: some View {
        let free = group.items.filter { model.lockReason($0) == nil }, usable = model.moving ? [] : free
        let count = group.items.filter { model.checked.contains($0.id) }.count
        // With only doubtful rows left to pick, the box can still clear the ones picked by hand.
        let nothing = count == 0 && !usable.contains(where: model.bulk)
        HStack(spacing: 9) {
            Button { model.toggleSet(usable) } label: {
                Image(systemName: count == 0 ? "square" : count >= usable.count ? "checkmark.square.fill" : "minus.square.fill")
                    .font(.system(size: 15)).foregroundStyle(count == 0 ? Color.secondary : Ink.accent)
            }.buttonStyle(.plain).disabled(nothing).opacity(nothing ? 0.35 : 1)
                .accessibilityLabel(group.id + " 전체 선택")
                .accessibilityValue(count == 0 ? "선택 안 됨" : count >= usable.count ? "선택됨" : "일부 선택됨")
            Button(action: toggleOpen) {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(group.id).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            if group.doubts > 0 {
                                Label("주의 \(group.doubts)개", systemImage: "exclamationmark.triangle").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.clay).fixedSize()
                                    .help("주의 항목은 묶음 선택에 포함되지 않습니다. 펼쳐서 하나씩 고르세요.")
                            }
                        }
                        Text(group.summary { mode == .remains ? $0.owner : $0.kind.rawValue } + "  ·  마지막 변경 "
                             + group.newest.formatted(.dateTime.year().month().day().locale(Locale(identifier: "ko_KR"))))
                            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if free.count < group.items.count {
                        Label("\(group.items.count - free.count)개 잠김", systemImage: "lock.fill").font(.caption2).foregroundStyle(.secondary).fixedSize()
                    }
                    Text("\(group.items.count)개").font(.caption).foregroundStyle(.secondary).fixedSize()
                    Text(Usage.text(group.bytes, partial: group.partial)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .frame(minWidth: 78, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "접기" : "파일 목록 펼치기")
        }.padding(.vertical, 10)
    }
}
struct RowsPanel: View {
    @ObservedObject var model: HouseModel
    let mode: Page
    @HouseState private var search = ""
    @HouseState private var kind = "전체 항목"
    @HouseState private var owner = "모든 도구"
    @HouseState private var age = 0
    @HouseState private var expanded = Set<String>()
    var rows: [Candidate] {
        let cutoff = Date().addingTimeInterval(-Double(age) * 86400)
        return model.candidates.filter { c in
            (kind == "전체 항목" || c.kind.rawValue == kind)
              && (owner == "모든 도구" || c.owner.hasPrefix(owner))
              && (age == 0 || c.date < cutoff)
              && (search.isEmpty || (c.url.path + c.title + c.owner + c.group).localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        let visible = rows
        let groups = mode == .apps ? [] : CandidateGroup.make(visible)
        return VStack(alignment: .leading, spacing: 8) {
            if mode == .agents || mode == .dev {
                HStack {
                    if mode == .agents {
                        Picker("도구", selection: $owner) { ForEach(["모든 도구","Claude","Codex"], id: \.self) { Text($0) } }.labelsHidden()
                    }
                    Picker("유형", selection: $kind) { ForEach(mode == .dev ? ["전체 항목","빌드 결과","의존성","캐시"] : ["전체 항목","캐시","로그","기록"], id: \.self) { Text($0) } }.labelsHidden()
                    Picker("수정일", selection: $age) {
                        Text("모든 날짜").tag(0); Text("7일 이전").tag(7); Text("14일 이전").tag(14); Text("30일 이전").tag(30); Text("90일 이전").tag(90)
                    }.labelsHidden()
                }.fixedSize()
                Text(mode == .dev ? "의존성을 지우면 다시 설치해야 합니다. 24시간 이내 변경된 빌드 결과와 의존성은 잠깁니다."
                    : "기록을 지우면 대화를 이어가지 못할 수 있습니다. 24시간 이내 사용한 기록은 잠깁니다.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if mode == .remains {
                Text("다른 프로그램에서 사용하는 파일일 수 있습니다. 경로를 확인하세요. 주의 표시가 있는 항목은 펼쳐서 하나씩 선택합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if mode != .apps { ListSearch(placeholder: "이름 또는 경로 검색", text: $search) }
            HStack {
                Text(mode == .apps ? "\(visible.count)개 항목" : "\(mode == .remains ? "소프트웨어" : "묶음") \(groups.count)개 · 항목 \(visible.count)개").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if mode != .apps && !groups.isEmpty {
                    let allOpen = groups.allSatisfy { expanded.contains($0.id) }
                    Button(allOpen ? "모두 접기" : "모두 펼치기") { expanded = allOpen ? [] : Set(groups.map(\.id)) }.font(.caption)
                }
                if mode == .dev {
                    Button("14일 지난 빌드·캐시 선택") {
                        let cutoff = Date().addingTimeInterval(-14 * 86400)
                        model.checked = Set(visible.filter { ($0.kind == .build || $0.kind == .cache) && $0.date < cutoff && model.eligible($0) }.map(\.id))
                    }.font(.caption).disabled(visible.isEmpty || model.moving)
                } else if mode != .remains {
                    Button(mode == .agents ? "캐시·로그 선택" : "캐시·로그·임시 파일 선택") {
                        model.checked = Set(visible.filter { $0.kind.disposable && model.eligible($0) }.map(\.id))
                    }.font(.caption).disabled(!visible.contains { $0.kind.disposable && model.eligible($0) })
                }
                // Most redraws have a row that settles this early, so do not go through thousands of them for the button's title.
                let eligible = visible.contains(where: model.bulk)
                let allSelected = eligible && !model.checked.isEmpty && visible.allSatisfy { model.checked.contains($0.id) || !model.bulk($0) }
                Button(allSelected ? "표시 항목 선택 해제" : "표시 항목 선택") { model.toggleSet(visible) }
                    .font(.caption).disabled(!eligible)
            }
            Divider()
            if model.loading {
                if mode == .apps { ProgressView("파일 검사 중…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { SniffingProgress(text: mode == .dev ? "프로젝트 검사 중…" : "파일 검색 중…") }
            } else if visible.isEmpty {
                Group {
                    if mode == .apps {
                        EmptyBlock(icon: "tray", title: "관련 파일 없음")
                    } else if model.candidates.isEmpty {
                        EmptyBlock(icon: "tray", title: "정리할 항목 없음", pose: .stretch)
                    } else {
                        EmptyBlock(icon: "tray", title: "검색 결과 없음", message: "필터나 검색어를 변경하세요.", pose: .listen)
                    }
                }.frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if mode == .apps {
                            ForEach(visible) { row in CandidateRow(model: model, row: row, mode: mode); Divider() }
                        } else {
                            ForEach(groups) { group in
                                let open = expanded.contains(group.id)
                                GroupHeader(model: model, group: group, mode: mode, open: open) {
                                    if open { expanded.remove(group.id) } else { expanded.insert(group.id) }
                                }
                                if open {
                                    ForEach(group.items) { row in
                                        CandidateRow(model: model, row: row, mode: mode).padding(.leading, 46)
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                let selected = model.selected
                Text("\(selected.count)개 선택 · " + selected.sizeText)
                    .font(.caption.monospacedDigit())
                let hidden = model.checked.isEmpty ? 0 : model.checked.subtracting(visible.map(\.id)).count
                if hidden > 0 {
                    Text("숨겨진 항목 \(hidden)개 포함").font(.caption).foregroundStyle(Ink.clay)
                    Button("선택 해제") { model.checked.removeAll() }.controlSize(.small)
                }
                Spacer()
                if model.moving { ProgressView().controlSize(.small) }
                if mode == .apps, let app = model.currentApp, app.source.cask != nil {
                    // Homebrew removes the app itself, so it is not a row. The chosen files go along with it.
                    Button("파일만 이동…") { model.review = Review(items: selected) }
                        .buttonStyle(ActionStyle()).disabled(selected.isEmpty || model.moving)
                    Button { model.reviewCask(app) } label: { Label("Homebrew로 제거…", systemImage: "trash") }
                        .buttonStyle(ActionStyle(primary: true)).disabled(model.moving || model.isRunning(app))
                } else {
                    let removing = mode == .apps && selected.contains { $0.kind == .app }
                    Button { model.review = Review(items: selected) } label: { Label(removing ? "앱 제거…" : "이동할 항목 확인…", systemImage: "trash") }
                        .buttonStyle(ActionStyle(primary: true)).disabled(selected.isEmpty || model.moving)
                }
            }
        }
    }
}

struct ReviewSheet: View {
    let review: Review
    @ObservedObject var model: HouseModel
    @HouseState private var clearPermissions = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: "휴지통으로 이동", subtitle: "선택한 \(review.items.count)개 항목 · " + review.items.sizeText)
            if review.items.contains(where: { [.history, .data, .prefs].contains($0.kind) }) {
                Label("설정, 데이터 또는 기록이 포함됩니다. 이동하면 작업을 이어가지 못할 수 있습니다.", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Ink.clay).font(.callout)
            }
            List(CandidateGroup.make(review.items)) { group in
                Section(group.id + "  ·  \(group.items.count)개  ·  " + group.items.sizeText) {
                    ForEach(group.items) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.kind.rawValue + "  ·  " + c.title).font(.headline)
                            Text(shortPath(c.url)).font(.caption).textSelection(.enabled)
                        }.padding(.vertical, 3)
                    }
                }
            }
            if review.items.filter({ $0.kind == .app }).count == 1, let body = review.items.first(where: { $0.kind == .app }), let app = model.resettable(model.apps.first { $0.id == body.id }) {
                PermissionToggle(app: app, on: $clearPermissions)
            }
            BackupLine(center: model.care)
            Text("공간을 확보하려면 휴지통을 비우세요.").foregroundStyle(.secondary).font(.caption)
            HStack { Spacer(); Button("취소") { model.review = nil }.keyboardShortcut(.cancelAction)
                Button("휴지통으로 이동") { model.submit(review.items, clearPermissions: clearPermissions) }.buttonStyle(ActionStyle(primary: true)) }
        }.padding(22).frame(width: 600, height: 440)
    }
}
