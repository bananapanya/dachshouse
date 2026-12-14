import SwiftUI

struct Overview: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    PageTitle(title: "저장 공간", subtitle: "디스크 사용량과 폴더별 변화를 확인하세요.")
                    Spacer()
                    Button("공간 경고") { model.care.section = .storage; model.switchPage(.care) }.buttonStyle(ActionStyle())
                    if let p = model.disk {
                        Label(p.date.formatted(.dateTime.hour().minute()), systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { model.refreshOverview() } label: { Label(model.scanningFolders.isEmpty ? "새로 고침" : "측정 중…", systemImage: "arrow.clockwise") }
                        .buttonStyle(ActionStyle()).disabled(!model.scanningFolders.isEmpty)
                }
                if let p = model.disk { CapacityTile(p: p) }
                SpaceComparisonView(model: model)
                TrendTile(points: model.history.points)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("모니터링 폴더").font(.system(size: 19, weight: .bold))
                        Text("\(model.history.folders.count)").foregroundStyle(.secondary)
                        Spacer()
                        Button { model.pickFolder() } label: { Label("폴더 추가", systemImage: "plus") }
                            .buttonStyle(ActionStyle())
                    }
                    Text("새로 고침을 누를 때만 측정합니다. 폴더를 열면 하위 항목의 크기와 증감을 볼 수 있어요.")
                        .font(.caption).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        if model.history.folders.isEmpty {
                            EmptyBlock(icon: "folder.badge.plus", title: "관찰할 폴더를 추가하세요", message: "작업 폴더나 다운로드 폴더의 크기를 비교할 수 있어요.")
                        }
                        ForEach(model.history.folders) { folder in
                            FolderLine(model: model, folder: folder)
                            if folder.id != model.history.folders.last?.id { Divider().padding(.leading, 57) }
                        }
                    }.panelStyle()
                }
                let changes = growth
                if !changes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("직전 측정보다 커진 하위 항목").font(.system(size: 19, weight: .bold))
                        VStack(spacing: 0) {
                            ForEach(changes.prefix(6), id: \.0) { row in
                                HStack {
                                    Image(systemName: "arrow.up.right").foregroundStyle(Ink.clay)
                                    Text(shortPath(URL(fileURLWithPath: row.0))).lineLimit(1).truncationMode(.middle)
                                    Spacer(); Text(changeText(row.1)).monospacedDigit().foregroundStyle(Ink.clay)
                                    Button { reveal(URL(fileURLWithPath: row.0)) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain)
                                }.padding(12)
                            }
                        }.panelStyle()
                    }
                }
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

struct CapacityTile: View {
    let p: VolumePoint
    var body: some View {
        let used = max(0, p.total - p.free)
        let fraction = min(1, Double(used) / Double(max(p.total, 1)))
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Label("여유 공간", systemImage: "internaldrive").font(.system(size: 12, weight: .semibold))
                Text(diskText(p.free)).font(.system(size: 47, weight: .semibold, design: .rounded))
                    .tracking(-2).minimumScaleFactor(0.74).lineLimit(1)
                Text("전체 " + diskText(p.total)).font(.subheadline)
                GeometryReader { geo in
                    Capsule().fill(Color.primary.opacity(0.12)).overlay(alignment: .leading) {
                        Capsule().fill(Ink.accent).frame(width: geo.size.width * fraction)
                    }
                }.frame(height: 7).padding(.top, 6)
                HStack { Text("사용 중 " + diskText(used)); Spacer(); Text("\(Int(fraction * 100))%") }
                    .font(.caption.monospacedDigit())
            }.frame(minWidth: 185, maxWidth: .infinity, alignment: .leading)
            HouseArt().frame(maxWidth: .infinity, maxHeight: 158)
        }.padding(.horizontal, 24).padding(.vertical, 15).frame(height: 187)
            .foregroundStyle(Ink.heroText)
            .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16))

    }
}
struct TrendTile: View {
    let points: [VolumePoint]
    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Label("사용량 추이", systemImage: "waveform.path.ecg").font(.headline)
                Text("최근 24시간").font(.caption).foregroundStyle(.secondary)
            }
            let samples = points.filter { Date().timeIntervalSince($0.date) <= 86400 }
            let values = samples.map { $0.total - $0.free }
            let delta = (values.last ?? 0) - (values.first ?? 0)
            Text(values.count > 1 ? changeText(delta) : "첫 측정").font(.system(size: 25, weight: .semibold, design: .rounded))
            Canvas { ctx, size in
                let maxY = size.height - 3
                for f in [0.1, 0.5, 0.9] {
                    var line = Path(); line.move(to: CGPoint(x: 0, y: maxY * f)); line.addLine(to: CGPoint(x: size.width, y: maxY * f))
                    ctx.stroke(line, with: .color(.secondary.opacity(0.2)), style: .init(lineWidth: 0.8, dash: [3,4]))
                }
                guard let minV = values.min(), let maxV = values.max(), let first = samples.first else { return }
                let spread = Double(max(maxV - minV, 1))
                let duration = max((samples.last?.date ?? first.date).timeIntervalSince(first.date), 1)
                var line = Path()
                for (i, v) in values.enumerated() {
                    let x = 3 + (size.width - 6) * samples[i].date.timeIntervalSince(first.date) / duration
                    let y = maxV == minV ? maxY / 2 : 3 + (maxY - 6) * (1 - Double(v - minV) / spread)
                    let point = CGPoint(x: x, y: y)
                    if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    if i == values.count-1 { ctx.fill(Path(ellipseIn: CGRect(x: x-3, y: y-3, width: 6, height: 6)), with: .color(Ink.accent)) }
                }
                ctx.stroke(line, with: .color(Ink.accent), lineWidth: 2)
            }.accessibilityHidden(true)
            Text(samples.last.map { dayTime($0.date) } ?? "측정 대기 중")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(height: 83).panelStyle()
    }
}
struct FolderLine: View {
    @ObservedObject var model: HouseModel
    let folder: Watched
    private var displayName: String {
        model.layout.watchLocations.first { $0.id == folder.id }?.name ?? folder.url.lastPathComponent
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").foregroundStyle(Ink.accent).font(.title3)
                .frame(width: 34, height: 34).background(Ink.active, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(displayName).font(.headline)
                Text(shortPath(folder.url)).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.scanningFolders.contains(folder.path) { ProgressView().controlSize(.small) }
            if let issue = model.folderErrors[folder.path] { Text("측정 실패").foregroundStyle(Ink.clay).help(issue) }
            else if let snapshot = folder.last {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(diskText(snapshot.bytes) + (snapshot.partial ? "+" : "")).font(.headline.monospacedDigit())
                    Text(snapshot.partial || folder.before?.partial == true ? "비교 불가" :
                         folder.before.map { changeText(snapshot.bytes - $0.bytes) } ?? "첫 측정")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            Menu {
                Button("지금 측정") { model.measure(folder.url) }
                Button("폴더 열기") { showFolder(folder.url) }
                Button("모니터링 목록에서 제거") { model.stopWatching(folder.path) }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.padding(14).contentShape(Rectangle()).onTapGesture { model.openFolder = folder.url }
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
                    HStack(spacing: 12) {
                        Image(systemName: row.directory ? "folder" : "doc").foregroundStyle(Ink.accent)
                        Text(row.url.lastPathComponent).lineLimit(1); Spacer()
                        if reference?.partial == false && !current.partial {
                            Text(changeText(row.usage.bytes - (old[row.path] ?? 0))).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(row.usage.text).monospacedDigit().frame(width: 88, alignment: .trailing)
                        Image(systemName: row.directory ? "chevron.right" : "magnifyingglass").foregroundStyle(.secondary)
                    }.contentShape(Rectangle()).onTapGesture {
                        if row.directory { path = row.url } else { reveal(row.url) }
                    }.padding(.vertical, 3)
                }.listStyle(.plain)
            } else if let problem { EmptyBlock(icon: "folder.badge.questionmark", title: "이 폴더를 읽을 수 없어요", message: problem) }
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
