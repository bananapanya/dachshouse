import SwiftUI

struct Overview: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageTitle(title: Page.overview.rawValue)
                    Spacer()
                    Button("여유 공간 알림") { model.care.section = .storage; model.switchPage(.care) }.buttonStyle(ActionStyle())
                    if let p = model.disk { MeasuredLabel(date: p.date) }
                    RefreshButton(busy: !model.scanningFolders.isEmpty) { model.refreshOverview() }
                }
                if let p = model.disk {
                    CapacityBand(now: p, points: model.history.points)
                    if let extra = model.reclaimable {
                        Text(ReclaimableSpace.note(extra)).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                SpaceComparisonView(model: model)
                let changes = growth
                if !changes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(title: "크기가 늘어난 항목")
                        VStack(spacing: 0) {
                            ForEach(changes.prefix(6), id: \.0) { row in
                                HStack {
                                    Image(systemName: "arrow.up.right").foregroundStyle(Ink.clay)
                                    Text(shortPath(URL(fileURLWithPath: row.0))).lineLimit(1).truncationMode(.middle)
                                    Spacer(); Text(changeText(row.1)).monospacedDigit().foregroundStyle(Ink.clay)
                                    RevealButton(url: URL(fileURLWithPath: row.0))
                                }.padding(12)
                            }
                        }.panelStyle()
                    }
                }
                MenuItemCard(metric: .disk, model: model)
            }.padding(26)
        }.onAppear { model.refreshCapacityIfStale() }
    }
    var growth: [(String, Int64)] {
        var changes = [String: Int64]()
        for f in model.history.folders {
            guard let old = f.before, let new = f.last, !old.partial, !new.partial,
                  model.folderErrors[f.path] == nil else { continue }
            let earlier = Dictionary(uniqueKeysWithValues: old.rows.map { ($0.path, $0.usage) })
            for row in new.rows where !row.usage.partial && earlier[row.path]?.partial != true {
                let delta = row.usage.bytes - (earlier[row.path]?.bytes ?? 0)
                if delta > 0 { changes[row.path] = delta }
            }
        }
        return changes.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }
}

/// Free space now, and how the used space moved over the last day.
struct CapacityBand: View {
    let now: VolumePoint
    let points: [VolumePoint]
    var body: some View {
        let used = max(0, now.total - now.free)
        let fraction = min(1, Double(used) / Double(max(now.total, 1)))
        let day = points.filter { (0...86400).contains(now.date.timeIntervalSince($0.date)) && $0.total == now.total }
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("여유 공간").font(.headline)
                BigValue(value: diskText(now.free), suffix: "/  " + diskText(now.total), size: 40)
                Meter(fraction: fraction, color: Ink.disk)
                HStack { Text("사용 중 " + diskText(used)); Spacer(); Text("\(Int(fraction * 100))%") }
                    .font(.caption.monospacedDigit())
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("최근 24시간 사용량").font(.headline)
                    Spacer()
                    if let first = day.first, let last = day.last, day.count > 1 {
                        Text(changeText((last.total - last.free) - (first.total - first.free))).font(.callout.weight(.semibold).monospacedDigit())
                    }
                }
                if let first = day.first, let last = day.last, day.count > 1 {
                    Sparkline(points: day.map { ($0.date, Double($0.total - $0.free)) }, color: Ink.disk).frame(maxHeight: .infinity)
                    HStack { Text(dayTime(first.date)); Spacer(); Text(dayTime(last.date)) }.font(.caption.monospacedDigit())
                } else {
                    Text("두 번째 측정부터 변화가 표시됩니다.").font(.callout).foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.heroStyle(height: 146)
    }
}

struct FolderBrowser: View {
    let root: URL
    let watch: Watched?
    @Environment(\.dismiss) var dismiss
    @HouseState private var path: URL
    @HouseState private var current: FolderSnapshot?
    @HouseState private var problem: String?
    init(root: URL, watch: Watched?) {
        self.root = root; self.watch = watch
        _path = State(initialValue: root)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { path = path.deletingLastPathComponent() } label: { Image(systemName: "chevron.left") }.disabled(path.path == root.path)
                    .help("상위 폴더").accessibilityLabel("상위 폴더")
                PageTitle(title: path.lastPathComponent, subtitle: shortPath(path))
                Spacer()
                Button("폴더 열기") { showFolder(path) }
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let current {
                HStack {
                    Text("합계 " + diskText(current.bytes) + (current.partial ? "+ · 일부 접근 제한" : "")).font(.headline)
                    Spacer(); Text(dayTime(current.date)).font(.caption).foregroundStyle(.secondary)
                }
                let sum = max(1, current.bytes)
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(Array(current.rows.prefix(5).enumerated()), id: \.element.id) { i, row in
                            Rectangle().fill(Ink.colors[i]).frame(width: geo.size.width * Double(row.usage.bytes) / Double(sum))
                        }
                    }
                }.frame(height: 14).background(.secondary.opacity(0.15), in: Capsule()).clipShape(Capsule())
                let reference = path.path == root.path ? watch?.before : nil
                let old = Dictionary(uniqueKeysWithValues: (reference?.rows ?? []).map { ($0.path, $0.usage.bytes) })
                List(current.rows) { row in
                    Button {
                        if row.directory { path = row.url } else { reveal(row.url) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: row.directory ? "folder" : "doc").foregroundStyle(Ink.accent)
                            Text(row.url.lastPathComponent).lineLimit(1); Spacer()
                            if reference?.partial == false && !current.partial {
                                Text(changeText(row.usage.bytes - (old[row.path] ?? 0))).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(row.usage.text).monospacedDigit().frame(width: 88, alignment: .trailing)
                            Image(systemName: row.directory ? "chevron.right" : "magnifyingglass").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint(row.directory ? "폴더 열기" : "Finder에서 보기").padding(.vertical, 3)
                }.listStyle(.plain)
            } else if let problem { EmptyBlock(icon: "folder.badge.questionmark", title: "폴더를 읽을 수 없음", message: problem) }
            else { ProgressView("용량 계산 중…").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.padding(22).frame(minWidth: 620, idealWidth: 730, minHeight: 430, idealHeight: 520)
        .task(id: path) {
            current = nil; problem = nil
            let target = path
            if target.path == root.path, let last = watch?.last { current = last; return }
            let result = await Task.detached(priority: .utility) { Result { try FolderSnapshot.scan(target) } }.value
            guard !Task.isCancelled else { return }
            switch result { case .success(let snapshot): current = snapshot; case .failure(let e): problem = e.localizedDescription }
        }
    }
}
