import AppKit
import SwiftUI

struct Content: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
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
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 1) // A page that scrolls would reach under the title bar, and macOS draws a lighter strip there.
                .background(Ink.paper)
        }
        .tint(Ink.accent)
        .background(WindowVisibility { visible in
            memory.setWindowVisible(visible)
            if visible && model.page == .mac { model.refreshCapacityIfStale() }
        })
        .onDisappear { memory.setWindowVisible(false) }
        .background(UpdateBadgeAccessory())
        .sheet(isPresented: $model.editingWidget) { WidgetEditor(model: model) }
        .sheet(item: $model.appFocus) { focus in
            AppResourceSheet(focus: focus, model: model).environmentObject(memory)
        }
        .sheet(item: $model.caskReview) { CaskSheet(plan: $0, model: model) }
        .sheet(isPresented: $model.confirmPermissions) { PermissionSheet(model: model) }
        .sheet(isPresented: $model.confirmEmpty) { EmptyTrashSheet(model: model) }
        .sheet(item: $model.review) { ReviewSheet(review: $0, model: model) }
        .sheet(item: $model.tidyReview) { TidySheet(review: $0, model: model) }
        // Menu shortcuts still change the page behind a sheet. Here that does not close the editor with unsaved rules.
        .sheet(isPresented: $model.editingRules) { SortRulesSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.openFolder != nil }, set: { if !$0 { model.openFolder = nil } })) {
            if let url = model.openFolder { FolderBrowser(root: url, watch: model.history.folders.first { $0.path == url.path }) }
        }
        .sheet(item: $model.notice) { note in
            NoticeSheet(note: note, openTrash: { model.notice = nil; model.switchPage(.trash) }) { model.notice = nil }
        }
        // Quitting takes a few seconds. By then another page may be open.
        .sheet(item: $memory.result) { note in NoticeSheet(note: note) { memory.result = nil } }
        .preferredColorScheme(model.appearance.scheme)
        // The launch and quit notifications leave out apps that live only in the menu bar.
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications, options: .new).receive(on: RunLoop.main)) { _ in model.refreshRunning() }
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
        }.padding(22).frame(width: 520, height: 250).background(QuitsWhileOpen())
    }
}
/// AppKit refuses to quit while a sheet is open. A notice holds nothing to lose, and one is open when the move ends that quitting waited for.
private struct QuitsWhileOpen: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}
