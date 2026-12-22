import SwiftUI

struct SpaceComparisonView: View {
    @ObservedObject var model: HouseModel
    @HouseState private var period = SpacePeriod.yesterday

    var body: some View {
        let now = Date()
        let rows = model.history.folders.map {
            FolderComparison($0, period: period, failed: model.folderErrors[$0.path] != nil, now: now)
        }.sorted {
            if $0.change == $1.change { return $0.id < $1.id }
            return ($0.change ?? .min) > ($1.change ?? .min)
        }
        let locations = model.layout.watchLocations
        let available = locations.filter { location in !rows.contains { $0.id == location.id } && fm.fileExists(atPath: location.id) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(title: "폴더별 용량", count: rows.count)
                Spacer()
                Picker("비교 시점", selection: $period) {
                    ForEach(SpacePeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                AddFolderButton(title: "폴더 추가", suggested: available.map { location in
                    (location.name, { model.watchFolder(location.url) })
                }) { model.pickFolder() }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if let end = model.disk, let old = period.volume(model.history.points, latest: end) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Mac 여유 공간 " + changeText(end.free - old.free)).font(.headline)
                            Text(dayTime(old.date) + " → " + dayTime(end.date)).font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("비교할 디스크 기록 없음").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(15)
                ForEach(rows) { row in
                    Divider()
                    comparison(row, location: locations.first { $0.id == row.id })
                }
                if rows.isEmpty {
                    Divider()
                    EmptyBlock(icon: "folder.badge.plus", title: "측정 폴더 없음", message: "크기 변화를 비교할 폴더를 추가하세요.")
                }
            }.panelStyle()
            Text("폴더는 추가하거나 새로 고칠 때만 측정합니다. ‘급증’은 1GB 이상, 또는 100MB 이상이면서 50% 이상 늘어난 경우입니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func comparison(_ row: FolderComparison, location: WatchLocation?) -> some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(location?.name ?? row.folder.url.lastPathComponent).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    if row.rapid { Text("급증").font(.caption.bold()).foregroundStyle(Ink.clay) }
                }
                if row.note == nil, let a = row.start, let b = row.end {
                    Text(dayTime(a.date) + " → " + dayTime(b.date))
                        .help(diskText(a.bytes) + " → " + diskText(b.bytes))
                } else { Text(shortPath(row.folder.url)) }
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 5)
            if model.scanningFolders.contains(row.id) { ProgressView().controlSize(.small) }
            else if let change = row.change {
                Text(changeText(change)).font(.callout.monospacedDigit()).foregroundStyle(change > 0 ? Ink.clay : .secondary)
            } else {
                Text(row.note ?? "—").font(.callout).foregroundStyle(model.folderErrors[row.id] == nil ? .secondary : Ink.clay)
                    .help(model.folderErrors[row.id] ?? "")
                Button("측정") { model.measure(row.folder.url) }.controlSize(.small)
            }
            if let last = row.folder.last {
                Text(Usage.text(last.bytes, partial: last.partial)).font(.headline.monospacedDigit()).frame(minWidth: 84, alignment: .trailing)
            }
            Menu {
                Button("지금 측정") { model.measure(row.folder.url) }
                Button("Finder에서 열기") { showFolder(row.folder.url) }
                if let page = location?.page { Button(page.rawValue + " 화면으로 이동") { model.switchPage(page) } }
                Divider()
                Button("목록과 측정 기록에서 제거") { model.stopWatching(row.id) }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel((location?.name ?? row.folder.url.lastPathComponent) + " 메뉴")
            Button { model.openFolder = row.folder.url } label: { Image(systemName: "chevron.right").frame(width: 19) }
                .buttonStyle(.plain).help("폴더별 상세 내역").accessibilityLabel("폴더별 상세 내역")
        }.padding(.horizontal, 15).padding(.vertical, 10)
    }
}
