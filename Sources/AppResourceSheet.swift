import SwiftUI

struct AppResourceSheet: View {
    let focus: AppFocus
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @Environment(\.dismiss) private var dismiss
    @HouseState private var storage: AppDiskUsage?
    @HouseState private var measuring = true
    @HouseState private var revision = 0
    @HouseState private var cacheTab = false

    private var matches: [MemoryGroup] { memory.groups.filter(focus.matches) }
    private var group: MemoryGroup? { matches.count == 1 ? matches.first : nil }
    private var otherPaths: Set<String> { focus.otherPaths(apps: model.apps, running: memory.groups) }
    private var shared: Bool { storage?.shared == true || !otherPaths.isEmpty }
    private var known: MacApp? { model.apps.first { $0.id == focus.path && $0.bundle == focus.bundle } }
    private var processNote: String {
        if memory.processes == nil { return memory.refreshing ? "프로세스 확인 중…" : "프로세스 목록을 읽지 못했어요." }
        if matches.count > 1 { return "이 위치의 앱이 여러 개 실행 중이에요. 메모리에서 PID별로 확인하세요." }
        return focus.instance == nil ? "이 위치에서 실행 중인 앱을 찾지 못했어요." : "선택한 실행을 찾지 못했어요. 재실행했다면 앱을 다시 선택하세요."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 13) {
                AppLogo(url: focus.url, size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(focus.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                        if let source = storage?.source ?? known?.source {
                            Label(source.channel.rawValue, systemImage: source.channel.icon)
                                .font(.caption.weight(.medium)).fixedSize().foregroundStyle(Ink.accent)
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Ink.active, in: Capsule())
                                .help(source.evidence)
                        }
                    }
                    Text(shortPath(focus.url)).font(.caption).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary).textSelection(.enabled).help(focus.url.path)
                }
                Spacer()
                Button { reveal(focus.url) } label: { Image(systemName: "folder") }
                    .help("Finder에서 앱 보기").accessibilityLabel("Finder에서 앱 보기")
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                memoryCard
                storageCard
            }
            if let group {
                HStack(spacing: 14) {
                    Label("CPU", systemImage: "cpu").font(.headline)
                    Text(cpuPercent(memory.appCPU.current[group.id])).font(.headline.monospacedDigit())
                    let points = memory.appCPU.samples[group.id] ?? []
                    if points.count > 1 {
                        TrendLine.cpu(points, interval: memory.interval).frame(height: 28)
                    } else { Spacer() }
                    Text("최근 5분 · 코어 1개 기준").font(.caption).foregroundStyle(.secondary)
                    Button(memory.diagnostics.tracked.contains(group.id) ? "추적 중지" : "메모리 추적") { memory.track(group) }
                        .help("이 앱을 종료할 때까지 Mac 진단에서 최대 두 시간의 메모리 추이를 봅니다. 창을 가려도 약 1분마다 확인해요.")
                }
            }
            HStack {
                Picker("세부 내역", selection: $cacheTab) {
                    Text("프로세스").tag(false)
                    Text("캐시 위치").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 202)
                Spacer()
                if cacheTab {
                    Text("확인한 캐시 폴더만 합산해요.")
                } else if let group {
                    Text("PID \(String(group.id.pid))  ·  하위 프로세스 \(group.members.count - 1)개 포함")
                }
            }.font(.caption).foregroundStyle(.secondary)
            Group {
                if cacheTab { cacheList }
                else if let group { ProcessTable(processes: group.members) }
                else { message(processNote) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(14).panelStyle()
            HStack {
                if shared {
                    Label("같은 앱의 다른 사본이 있어 캐시를 공유할 수 있어요.", systemImage: "square.on.square")
                        .foregroundStyle(Ink.clay)
                } else {
                    Text(cacheTab ? "앱 본체 용량에는 캐시와 사용자 데이터가 포함되지 않아요." : "메모리는 하위 프로세스를 합산해요. 상주 메모리에는 공유 영역이 포함될 수 있어요.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    measuring = true
                    revision += 1
                } label: { Label("디스크 다시 측정", systemImage: "arrow.clockwise") }
                    .buttonStyle(ActionStyle()).disabled(measuring)
            }.font(.caption)
        }
        .padding(22).frame(width: 684, height: 542).background(Ink.paper).tint(Ink.accent)
        .onAppear { memory.display(.detail, visible: true) }
        .onDisappear { memory.display(.detail, visible: false) }
        .task(id: revision) {
            let layout = model.layout, others = otherPaths, source = known?.source
            let job = Task.detached(priority: .utility) {
                layout.measureApp(focus, otherPaths: others, source: source)
            }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled else { return }
            storage = result
            measuring = false
        }
    }

    private var memoryCard: some View {
        let change = group.flatMap { memory.baseline?.change(for: $0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("메모리", systemImage: "memorychip").font(.headline)
                Spacer()
                if let date = memory.reading?.date, group != nil {
                    Text(date.formatted(.dateTime.hour().minute().second())).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                metric("사용 중", memoryText(group?.bytes))
                metric("기준 대비 변화", change.map { memoryChangeText($0.bytes) } ?? "—",
                       highlight: (change?.bytes ?? 0) > 0)
            }
            Text(change.map { dayTime($0.date) + " 기준" } ?? "비교할 측정값이 없어요.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).panelStyle()
    }

    private var storageCard: some View {
        let pending = measuring ? "측정 중…" : "확인 불가"
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("디스크", systemImage: "internaldrive").font(.headline)
                Spacer()
                if measuring { ProgressView().controlSize(.small) }
                else if let storage { Text(dayTime(storage.date)).font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 8) {
                metric("앱 본체", storage?.body.text ?? pending)
                metric(shared ? "공유 캐시" : "캐시", storage?.cacheText ?? pending)
            }
            Text(storage?.incomplete == true || storage?.body.partial == true ? "일부 경로를 읽지 못했어요." :
                (storage == nil && !measuring ? "앱 위치 또는 접근 권한을 확인하세요." : "사용자 문서와 설정은 제외해요."))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).panelStyle()
    }

    private func metric(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(highlight ? Ink.clay : Ink.heroText).lineLimit(1).minimumScaleFactor(0.68)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var cacheList: some View {
        if let storage, !storage.caches.isEmpty {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(storage.caches) { cache in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(Ink.accent)
                            Text(shortPath(cache.url)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                .help(cache.url.path)
                            Spacer()
                            Text(cache.size.text).monospacedDigit()
                            Button { reveal(cache.url) } label: { Image(systemName: "arrow.up.right.square") }
                                .buttonStyle(.plain).help("Finder에서 보기").accessibilityLabel("캐시 위치 보기")
                        }
                    }
                }
            }
        } else {
            message(measuring ? "캐시 확인 중…" : storage?.incomplete == false ?
                    "이 앱에 연결할 수 있는 캐시 폴더를 찾지 못했어요." : "캐시 위치를 확인할 수 없어요.")
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
