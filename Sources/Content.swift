import AppKit
import SwiftUI

struct Content: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var updates = Updates.shared
    @EnvironmentObject private var memory: MemoryMonitor
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    DachsHeaderButton(model: model, size: 40)
                    Text("DachsHouse").font(.system(size: 18, weight: .semibold, design: .rounded)).tracking(-0.5)
                }.padding(.top, 18).padding(.bottom, 16)
                GeometryReader { area in
                    let height = min(32, max(24, floor((area.size.height - 20) / CGFloat(Page.allCases.count)) - 2))
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Page.allCases) { p in
                                if p == .apps { Divider().overlay(Ink.navText.opacity(0.14)).padding(.vertical, 9) }
                                Button { model.switchPage(p) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: p.symbol).frame(width: 19)
                                        Text(p.rawValue).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                                        Spacer()
                                        if model.page == p { Circle().fill(Ink.accent).frame(width: 5, height: 5) }
                                    }.padding(.horizontal, 12).frame(height: height).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .foregroundStyle(model.page == p ? Ink.navText : Ink.navText.opacity(0.78))
                                    .background(model.page == p ? Ink.navSelected : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .padding(.bottom, 2)
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
                if let version = updates.available {
                    Button { updates.check() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 17)).foregroundStyle(Ink.clay)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("새 버전이 나왔어요").font(.system(size: 12, weight: .semibold))
                                Text(version + " 설치하기").font(.system(size: 10)).opacity(0.75)
                            }
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain).background(Ink.navSelected, in: RoundedRectangle(cornerRadius: 8))
                        .help("DachsHouse " + version + " 설치").padding(.bottom, 12)
                }
                Picker("화면 테마", selection: $model.appearance) {
                    ForEach(AppearanceChoice.allCases, id: \.self) { choice in Text(choice.label).tag(choice) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
                    .accessibilityLabel("화면 테마").padding(.bottom, 12)
                Divider().overlay(Ink.navText.opacity(0.14)).padding(.bottom, 12)
                HStack {
                    Label(model.tidySettings.autoSort > 0 ? "폴더 자동 분류 중" : "이 Mac에만 기록 저장",
                          systemImage: model.tidySettings.autoSort > 0 ? "folder.badge.gearshape" : "lock")
                        .font(.system(size: 10)).foregroundStyle(Ink.navText.opacity(0.72))
                    Spacer(minLength: 0)
                    SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.plain)
                        .help("DachsHouse 설정").accessibilityLabel("DachsHouse 설정")
                }.padding(.bottom, 17)
            }.padding(.horizontal, 12).frame(width: 177).frame(maxHeight: .infinity).foregroundStyle(Ink.navText).background(Ink.side)
            Group {
                switch model.page {
                case .mac: MacView(model: model)
                case .care: CareView(model: model, center: model.care)
                case .diagnosis: DiagnosisView(model: model)
                case .activity: ActivityView(model: model)
                case .network: NetworkView(model: model)
                case .background: BackgroundView(model: model)
                case .memory: MemoryView().environmentObject(model)
                case .overview: Overview(model: model)
                case .apps: AppsView(model: model)
                case .trash: TrashView(model: model)
                case .tidy: TidyView(model: model)
                case .battery: BatteryView(model: model)
                case .dev, .agents, .remains: CleanupPage(model: model).id(model.page)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Ink.paper)
        }
        .tint(Ink.accent)
        .background(WindowVisibility { visible in
            memory.setWindowVisible(visible)
            if visible && model.page == .mac { model.refreshCapacityIfStale() }
        })
        .onDisappear { memory.setWindowVisible(false) }
        .sheet(isPresented: $model.editingWidget) { WidgetEditor(model: model) }
        .sheet(item: $model.appFocus) { focus in
            AppResourceSheet(focus: focus, model: model).environmentObject(memory)
        }
        .sheet(item: $model.caskReview) { CaskSheet(plan: $0, model: model) }
        .sheet(isPresented: $model.confirmPermissions) { PermissionSheet(model: model) }
        .sheet(isPresented: $model.confirmEmpty) { EmptyTrashSheet(model: model) }
        .sheet(item: $model.review) { ReviewSheet(review: $0, model: model) }
        .sheet(item: $model.tidyReview) { TidySheet(review: $0, model: model) }
        .sheet(isPresented: Binding(get: { model.openFolder != nil }, set: { if !$0 { model.openFolder = nil } })) {
            if let url = model.openFolder { FolderBrowser(root: url, watch: model.history.folders.first { $0.path == url.path }) }
        }
        .sheet(item: $model.notice) { note in
            NoticeSheet(note: note, openTrash: { model.notice = nil; model.switchPage(.trash) }) { model.notice = nil }
        }
        .preferredColorScheme(model.appearance.scheme)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in model.refreshRunning() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in model.refreshRunning() }
    }
}
struct NoticeSheet: View {
    let note: Notice
    var openTrash: () -> Void = {}
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(note.title).font(.title2.bold())
                    ScrollView { Text(note.detail).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }
                if note.trashed { PoseArt(pose: .retrieve, height: 140) }
            }
            HStack {
                if note.trashed { Button("휴지통 보기") { openTrash() } }
                Spacer(); Button("확인") { close() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 520, height: 250)
    }
}
