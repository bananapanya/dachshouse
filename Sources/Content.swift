import AppKit
import SwiftUI

struct Content: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 40, height: 40)
                    Text("DachsHouse").font(.system(size: 18, weight: .semibold, design: .rounded)).tracking(-0.5)
                }.padding(.top, 24).padding(.bottom, 28)
                ForEach(Page.allCases) { p in
                    Button { model.switchPage(p) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: p.symbol).frame(width: 19)
                            Text(p.rawValue).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                            Spacer()
                            if model.page == p { Circle().fill(Ink.gold).frame(width: 5, height: 5) }
                        }.padding(.horizontal, 12).padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .foregroundStyle(model.page == p ? .white : .white.opacity(0.72))
                        .background(model.page == p ? Color.white.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.bottom, 4)
                }
                Spacer()
                if model.page != .overview {
                    HouseArt().frame(height: 70).padding(.bottom, 15)
                }
                Divider().overlay(.white.opacity(0.16)).padding(.bottom, 12)
                Label("이 Mac에서 측정 중", systemImage: "waveform.path.ecg").font(.caption).foregroundStyle(.white.opacity(0.72))
                    .padding(.bottom, 5)
                Text("디스크 1분 · 폴더 15분 간격").font(.system(size: 10)).foregroundStyle(.white.opacity(0.56))
                    .padding(.bottom, 17)
            }.padding(.horizontal, 12).frame(width: 177).frame(maxHeight: .infinity).foregroundStyle(.white).background(Ink.side)
            Group {
                switch model.page {
                case .overview: Overview(model: model)
                case .apps: AppsView(model: model)
                case .agents, .remains: CleanupPage(model: model).id(model.page)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Ink.paper)
        }
        .tint(Ink.accent)
        .sheet(item: $model.caskReview) { CaskSheet(plan: $0, model: model) }
        .sheet(item: $model.review) { ReviewSheet(review: $0, model: model) }
        .sheet(isPresented: Binding(get: { model.openFolder != nil }, set: { if !$0 { model.openFolder = nil } })) {
            if let url = model.openFolder { FolderBrowser(root: url, watch: model.history.folders.first { $0.path == url.path }) }
        }
        .sheet(item: $model.notice) { note in
            VStack(alignment: .leading, spacing: 15) {
                Text(note.title).font(.title2.bold())
                ScrollView { Text(note.detail).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Spacer(); Button("확인") { model.notice = nil }.keyboardShortcut(.defaultAction) }
            }.padding(22).frame(width: 520, height: 250)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in model.refreshRunning() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in model.refreshRunning() }
    }
}
