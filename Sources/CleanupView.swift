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
struct AppsView: View {
    @ObservedObject var model: HouseModel
    @HouseState private var query = ""
    @HouseState private var sortSize = false
    @HouseState private var status = "전체"
    @HouseState private var channel: Channel?
    var filtered: [MacApp] {
        let matches = model.apps.filter { app in
            (channel == nil || app.source.channel == channel) &&
            (query.isEmpty || (app.name + app.bundle).localizedCaseInsensitiveContains(query)) &&
            (status == "전체" || (status == "실행 중" ? model.running.contains(app.bundle) : !app.protected))
        }
        if sortSize { return matches.sorted { (model.appSizes[$0.id]?.bytes ?? -1) > (model.appSizes[$1.id]?.bytes ?? -1) } }
        return matches
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: "설치 앱", subtitle: "앱 본체와 관련 파일을 함께 확인하고 정리하세요.")
                Spacer()
                Button { model.pickFolder(appRoot: true) } label: { Label("검색 폴더 추가", systemImage: "folder.badge.plus") }
                    .buttonStyle(ActionStyle())
                Button { model.discover() } label: { Image(systemName: "arrow.clockwise") }.help("앱 목록 새로 고침")
            }.padding(.horizontal, 24).padding(.top, 22)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { channel = nil } label: {
                        SourcePill(label: "전체", icon: "square.grid.2x2", active: channel == nil, count: model.apps.count)
                    }.buttonStyle(.plain)
                    ForEach(Channel.allCases, id: \.self) { source in
                        Button { channel = source } label: {
                            SourcePill(label: source.rawValue, icon: source.icon, active: channel == source,
                                       count: model.apps.filter { $0.source.channel == source }.count)
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(.horizontal, 24)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("앱 이름 또는 번들 ID", text: $query).textFieldStyle(.roundedBorder)
                    HStack {
                        Picker("", selection: $status) { ForEach(["전체","실행 중","관리 가능"], id: \.self) { Text($0) } }
                            .labelsHidden().fixedSize()
                        Spacer()
                        Button { sortSize.toggle() } label: { Label(sortSize ? "용량순" : "이름순", systemImage: "arrow.up.arrow.down") }
                            .buttonStyle(.plain).font(.caption)
                    }
                    Text("\(filtered.count)개 앱").font(.caption).foregroundStyle(.secondary)
                    if model.inventoryBusy { ProgressView().controlSize(.small) }
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filtered) { app in
                                Button { model.selectApp(app.id) } label: {
                                    HStack(spacing: 8) {
                                        AppLogo(url: app.url, size: 30)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.name).lineLimit(1).font(.system(size: 12, weight: .medium))
                                            Text(app.source.channel.rawValue + "  ·  " + (model.appSizes[app.id]?.text ?? "계산 중"))
                                                .lineLimit(1).font(.system(size: 10)).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 1)
                                        if model.running.contains(app.bundle) { Circle().fill(Ink.accent).frame(width: 6, height: 6).help("실행 중") }
                                    }.padding(7).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .background(model.appID == app.id ? Ink.active : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                }.padding(11).frame(width: 208)
                Divider()
                if let app = model.currentApp {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            AppLogo(url: app.url, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name).font(.title3.bold()).lineLimit(1)
                                Text("v" + app.version + "  ·  " + (model.running.contains(app.bundle) ? "실행 중" : "종료됨") + "  ·  " + (model.appSizes[app.id]?.text ?? "용량 계산 중"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { reveal(app.url) } label: { Image(systemName: "folder") }.help("앱 위치 보기")
                        }
                        Text(app.bundle + "\n" + shortPath(app.url)).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                        if let date = app.modified { Text("수정 " + dayTime(date)).font(.caption).foregroundStyle(.secondary) }
                        SourceInfo(app: app, model: model)
                        if app.protected {
                            EmptyBlock(icon: "lock", title: "보호된 앱", message: "시스템 앱, 링크로 설치된 앱, 닥스하우스 본체는 정보만 표시해요.")
                            Spacer()
                        } else {
                            if model.running.contains(app.bundle) { Text("정리하려면 이 앱을 먼저 종료하세요.").font(.caption).foregroundStyle(Ink.clay) }
                            RowsPanel(model: model, mode: .apps)
                        }
                    }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else { EmptyBlock(icon: "app", title: "앱을 선택하세요", message: "검색 폴더를 추가해 다른 위치의 앱도 볼 수 있어요.") }
            }.panelStyle().padding(.horizontal, 24).padding(.bottom, 18)
        }
        .onChange(of: filtered.map(\.id)) { _, ids in
            if let first = ids.first {
                if !ids.contains(model.appID ?? "") { model.selectApp(first) }
            } else if model.appID != nil {
                model.appID = nil
                model.reloadCandidates()
            }
        }
    }
}

struct CleanupPage: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: model.page.rawValue, subtitle: model.page == .agents ? "Claude와 Codex가 이 Mac에 보관한 파일입니다." : "설치 앱과 연결되지 않은 번들 ID의 캐시와 로그입니다.")
                Spacer(); Button { model.reloadCandidates() } label: { Label("다시 검사", systemImage: "arrow.clockwise") }.buttonStyle(ActionStyle())
            }
            if model.page == .agents {
                HStack(spacing: 10) {
                    ForEach([Kind.cache, .log, .history], id: \.self) { k in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(k.rawValue, systemImage: k.symbol).font(.caption).foregroundStyle(.secondary)
                            Text(model.loading ? "…" : diskText(model.candidates.filter { $0.kind == k }.reduce(0) { $0 + $1.size.bytes }))
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
                    }
                }
            }
            RowsPanel(model: model, mode: model.page).padding(14).panelStyle()
        }.padding(24)
    }
}
struct RowsPanel: View {
    @ObservedObject var model: HouseModel
    let mode: Page
    @HouseState private var search = ""
    @HouseState private var kind = "전체 항목"
    @HouseState private var owner = "모든 도구"
    @HouseState private var age = 0
    var rows: [Candidate] {
        let cutoff = Date().addingTimeInterval(-Double(age) * 86400)
        return model.candidates.filter { c in
            let text = c.url.path + c.title + c.owner
            return (search.isEmpty || text.localizedCaseInsensitiveContains(search))
              && (kind == "전체 항목" || c.kind.rawValue == kind)
              && (owner == "모든 도구" || c.owner.hasPrefix(owner))
              && (age == 0 || c.date < cutoff)
        }
    }
    var body: some View {
        let visible = rows
        return VStack(alignment: .leading, spacing: 8) {
            if mode == .agents {
                HStack {
                    Picker("도구", selection: $owner) { ForEach(["모든 도구","Claude","Codex"], id: \.self) { Text($0) } }.labelsHidden()
                    Picker("유형", selection: $kind) { ForEach(["전체 항목","캐시","로그","기록"], id: \.self) { Text($0) } }.labelsHidden()
                    Picker("수정일", selection: $age) {
                        Text("모든 날짜").tag(0); Text("7일 이전").tag(7); Text("30일 이전").tag(30); Text("90일 이전").tag(90)
                    }.labelsHidden()
                }.fixedSize()
                Text("기록은 대화 재개에 쓰이는 로컬 원본입니다. 파일을 옮긴 후에도 앱의 목록이나 클라우드 기록은 남을 수 있어요.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if mode == .remains {
                Text("도우미 프로그램이나 별도 설치 도구가 쓰는 파일일 수 있어요. 경로를 확인하고 선택하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if mode != .apps { TextField("이름 또는 경로 검색", text: $search).textFieldStyle(.roundedBorder) }
            HStack {
                Text("\(visible.count)개 항목").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if mode != .remains {
                    Button("캐시·로그·임시만 선택") {
                        model.checked = Set(visible.filter { $0.kind.disposable && model.eligible($0) }.map(\.id))
                    }.font(.caption)
                }
                Button("표시 항목 선택/해제") { model.toggleSet(visible) }.font(.caption).disabled(visible.isEmpty)
            }
            Divider()
            if model.loading {
                ProgressView("파일 검사 중…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                EmptyBlock(icon: "tray", title: "표시할 항목이 없어요", message: mode == .apps ? "연결된 파일을 찾지 못했어요." : "필터 또는 검색어를 확인하세요.")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { row in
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
                                        Text(row.owner + "  ·  " + dayTime(row.date)).font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 4)
                                if !model.eligible(row) { Image(systemName: "lock.fill").font(.caption2).help("사용 중인 앱을 종료한 뒤 정리할 수 있어요.") }
                                Text(row.size.text).font(.caption.monospacedDigit()).lineLimit(1)
                                Button { reveal(row.url) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).help("위치 보기")
                            }.padding(.vertical, 8).contentShape(Rectangle()).contextMenu {
                                Button("파일 위치 보기") { reveal(row.url) }
                                Button("폴더 열기") { showFolder(row.url) }
                            }
                            Divider()
                        }
                    }
                }
            }
            Divider()
            HStack {
                let selected = model.selected
                Text("\(selected.count)개 선택 · " + diskText(selected.reduce(0) { $0 + $1.size.bytes }))
                    .font(.caption.monospacedDigit())
                Spacer()
                if model.moving { ProgressView().controlSize(.small) }
                Button { model.review = Review(items: selected) } label: { Label("정리 검토", systemImage: "trash") }
                    .buttonStyle(ActionStyle(primary: true)).disabled(selected.isEmpty || model.moving)
                    .opacity(selected.isEmpty ? 0.48 : 1)
            }
        }
    }
}

struct ReviewSheet: View {
    let review: Review
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: "휴지통으로 이동", subtitle: "선택한 \(review.items.count)개 항목 · " + diskText(review.items.reduce(0) { $0 + $1.size.bytes }))
            if review.items.contains(where: { [.history, .data, .prefs].contains($0.kind) }) {
                Label("설정, 사용자 데이터 또는 기록이 포함되어 있어요. 이동 후 작업을 이어가지 못할 수 있습니다.", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Ink.clay).font(.callout)
            }
            List(review.items) { c in
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.kind.rawValue + "  ·  " + c.title).font(.headline)
                    Text(shortPath(c.url)).font(.caption).textSelection(.enabled)
                }.padding(.vertical, 3)
            }
            Text("공간은 휴지통을 비우면 반환됩니다.").foregroundStyle(.secondary).font(.caption)
            HStack { Spacer(); Button("취소") { model.review = nil }.keyboardShortcut(.cancelAction)
                Button("휴지통으로 이동") { model.submit(review.items) }.buttonStyle(ActionStyle(primary: true)) }
        }.padding(22).frame(width: 600, height: 420)
    }
}
