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
        let available = locations.filter { location in !rows.contains { $0.id == location.id } }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("어디가 커졌을까?", systemImage: "chart.bar.xaxis").font(.system(size: 18, weight: .bold))
                Spacer()
                Picker("비교 시점", selection: $period) {
                    ForEach(SpacePeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 286)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if let end = model.disk, let old = period.volume(model.history.points, latest: end) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Mac 여유 공간  " + changeText(end.free - old.free)).font(.headline)
                            Text(dayTime(old.date) + " → " + dayTime(end.date)).font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("해당 시점의 디스크 비교 기록이 없어요.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !available.isEmpty {
                        Menu {
                            ForEach(available) { location in
                                Button(location.name) { model.watchFolder(location.url) }
                            }
                        } label: { Label("추천 폴더 추가", systemImage: "plus") }.fixedSize()
                            .help("선택한 폴더만 등록하고 바로 측정해요. 설치하지 않은 앱의 폴더는 측정할 수 없어요.")
                    }
                }.padding(15)
                ForEach(rows) { row in
                    Divider()
                    comparison(row, location: locations.first { $0.id == row.id })
                }
            }.panelStyle()
            Text("폴더는 새로 고침이나 추가 시점에 측정해요. 겹치는 경로와 다른 디스크가 포함될 수 있어 각각 표시해요. ‘급증’은 1GB 이상 또는 100MB 이상이면서 50% 이상 커진 경우예요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func comparison(_ row: FolderComparison, location: WatchLocation?) -> some View {
        HStack(spacing: 11) {
            Image(systemName: row.rapid ? "arrow.up.right.circle.fill" : "folder")
                .font(.title3).foregroundStyle(row.rapid ? Ink.clay : Ink.accent)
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
                Text(changeText(change)).font(.headline.monospacedDigit()).foregroundStyle(change > 0 ? Ink.clay : .secondary)
            } else {
                Text(row.note ?? "—").font(.callout).foregroundStyle(.secondary)
                Button("측정") { model.measure(row.folder.url) }.controlSize(.small)
            }
            if let page = location?.page {
                Button(page.rawValue) { model.switchPage(page) }.controlSize(.small)
                    .help(page.rawValue + " 화면으로 이동")
            }
            Button { model.openFolder = row.folder.url } label: { Image(systemName: "chevron.right").frame(width: 19) }
                .buttonStyle(.plain).help("폴더별 상세 내역").accessibilityLabel("폴더별 상세 내역")
        }.padding(.horizontal, 15).padding(.vertical, 10)
    }
}
