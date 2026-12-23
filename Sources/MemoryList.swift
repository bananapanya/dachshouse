import SwiftUI
import AppKit

private enum MemorySort: String, CaseIterable { case size = "사용량순", cpu = "CPU순", growth = "증가량순", name = "이름순" }
private enum AppFilter: String, CaseIterable { case all = "모든 앱", large = "1GB 이상", hidden = "가린 앱", protected = "보호된 앱" }

private struct MemoryRow: Identifiable {
    let process: MemoryProcess
    let group: MemoryGroup?
    let delta: Int64?
    var id: MemoryProcess.ID { process.id }
    var name: String { group?.app.name ?? process.name }
    var bytes: Int64 { group?.bytes ?? process.bytes }
}

struct MemoryList: View {
    let showProcesses: Bool
    @EnvironmentObject private var monitor: MemoryMonitor
    @EnvironmentObject private var model: HouseModel
    @HouseState private var query = ""
    @HouseState private var sort = MemorySort.size
    @HouseState private var filter = AppFilter.all
    @HouseState private var checked = Set<MemoryProcess.ID>()
    @HouseState private var review: MemoryReview?
    @HouseState private var details: MemoryRow?

    private var rows: [MemoryRow] {
        let items: [MemoryRow]
        if showProcesses {
            let baseline = monitor.baseline?.processes ?? [:]
            items = (monitor.processes ?? []).map { process in
                MemoryRow(process: process, group: nil, delta: baseline[process.id].map { process.bytes - $0 })
            }
        } else {
            items = monitor.groups.compactMap { group in
                if filter == .large && group.bytes < 1 << 30 { return nil }
                if filter == .hidden && !group.app.hidden { return nil }
                if filter == .protected && group.canQuit(protected: monitor.protected) { return nil }
                return MemoryRow(process: group.root, group: group, delta: monitor.baseline?.change(for: group)?.bytes)
            }
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { row in
            search.isEmpty || row.name.localizedCaseInsensitiveContains(search) || String(row.id.pid) == search ||
            row.group?.app.bundle.localizedCaseInsensitiveContains(search) == true
        }.sorted { left, right in
            switch sort {
            case .cpu: return (monitor.appCPU.current[left.id] ?? -1) > (monitor.appCPU.current[right.id] ?? -1)
            case .size: return left.bytes > right.bytes
            case .growth: return (left.delta ?? .min) > (right.delta ?? .min)
            case .name: return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        let visible = rows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ListSearch(placeholder: showProcesses ? "프로세스 이름 또는 PID" : "앱 이름 또는 PID", text: $query)
                    .frame(minWidth: 125, maxWidth: 205)
                if !showProcesses {
                    Picker("표시할 앱", selection: $filter) {
                        ForEach(AppFilter.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                    }.labelsHidden().fixedSize()
                }
                Picker("정렬", selection: Binding(get: { showProcesses && sort == .cpu ? .size : sort }, set: { sort = $0 })) {
                    ForEach(MemorySort.allCases.filter { !showProcesses || $0 != .cpu }, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().fixedSize()
                Spacer()
                if showProcesses {
                    Text("프로세스 \(visible.count)개").foregroundStyle(.secondary)
                } else {
                    let eligible = visible.compactMap(\.group).filter { $0.canQuit(protected: monitor.protected) }
                    let selection = eligible.filter { checked.contains($0.id) }
                    if !selection.isEmpty {
                        Text(memoryText(selection.reduce(0) { $0 + $1.bytes })).font(.callout.monospacedDigit())
                        Button("해제") { checked.removeAll() }.buttonStyle(.plain).foregroundStyle(Ink.accent)
                    } else if filter == .hidden && !eligible.isEmpty {
                        Button("가린 앱 선택") { checked = Set(eligible.map(\.id)) }.controlSize(.small)
                    }
                    Button(monitor.quitting ? "종료 확인 중…" : selection.isEmpty ? "선택한 앱 종료" : "앱 \(selection.count)개 종료") {
                        review = MemoryReview(groups: selection, force: false)
                    }.buttonStyle(ActionStyle(primary: true)).disabled(selection.isEmpty || monitor.quitting)
                }
            }.padding(.horizontal, 14).frame(height: 52)
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        if visible.isEmpty {
                            Text(monitor.processes == nil ? (monitor.refreshing ? "목록 확인 중…" : "목록 조회 실패 · 다시 시도하세요.") : query.isEmpty ? "조건에 맞는 앱 없음" : "검색 결과 없음")
                                .foregroundStyle(.secondary).padding(26)
                        }
                        ForEach(visible) { row in
                            line(row)
                            Divider().padding(.leading, 15)
                        }
                    } header: {
                        HStack(spacing: 12) {
                            Text(showProcesses ? "프로세스" : "앱 \(visible.count)개").padding(.leading, showProcesses ? 0 : 29)
                            Spacer()
                            Text("PID").frame(width: 58, alignment: .trailing)
                            if !showProcesses { Text("CPU").frame(width: 55, alignment: .trailing) }
                            Text(showProcesses ? "실행 후 최대" : "프로세스").frame(width: showProcesses ? 89 : 52, alignment: .trailing)
                            Text("변화").frame(width: 90, alignment: .trailing)
                            Text("사용 중").frame(width: 82, alignment: .trailing)
                            Color.clear.frame(width: showProcesses ? 16 : 72, height: 1)
                        }.padding(.horizontal, 15).listHeader()
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).id(showProcesses)
            Divider()
            HStack {
                Text(showProcesses ? "현재 계정에서 확인 가능한 프로세스" : "하위 프로세스 포함 · 방패 버튼으로 종료 보호")
                Spacer()
                if let start = monitor.baseline?.date {
                    Text(dayTime(start) + " 이후 변화").monospacedDigit()
                        .help("이후 실행한 앱은 첫 측정값 기준")
                }
                Button("기준 재설정") { monitor.resetBaseline() }.controlSize(.small).disabled(monitor.processes == nil)
                    .help("지금 사용량을 앱과 프로세스의 새 비교 기준으로 삼습니다")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 38)
        }.panelStyle()
            .onChange(of: showProcesses) { _, _ in
                query = ""; filter = .all; checked.removeAll()
                if sort == .cpu { sort = .size }
            }
            .onChange(of: visible.compactMap { $0.group?.id }) { _, ids in checked.formIntersection(ids) }
            .onChange(of: filter) { _, _ in checked.removeAll() }
            .onChange(of: query) { _, _ in checked.removeAll() }
            .sheet(item: $details) { MemoryDetails(row: $0) }
            .sheet(item: $review) { plan in
                MemoryQuitSheet(plan: plan) {
                    review = nil
                    checked.removeAll()
                    monitor.quit(plan)
                }
            }
    }

    private func line(_ row: MemoryRow) -> some View {
        HStack(spacing: 12) {
            if let group = row.group {
                let allowed = group.canQuit(protected: monitor.protected)
                Toggle(row.name, isOn: Binding(get: { checked.contains(row.id) && allowed }, set: { value in
                    if value { checked.insert(row.id) } else { checked.remove(row.id) }
                })).labelsHidden().toggleStyle(.checkbox).disabled(!allowed || monitor.quitting).frame(width: 17)
                Button { model.appFocus = AppFocus(group) } label: {
                    HStack(spacing: 12) {
                        AppLogo(url: group.app.url, size: 25)
                        Text(row.name).font(.system(size: 13, weight: .medium)).truncationMode(.middle)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(row.name + " 사용량 보기")
            } else {
                Text(row.name).font(.system(size: 13, weight: .medium)).truncationMode(.middle).help(row.name)
            }
            if row.group?.app.hidden == true { Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary).help("가린 앱") }
            Spacer(minLength: 0)
            Text(String(row.id.pid)).frame(width: 58, alignment: .trailing).foregroundStyle(.secondary)
            if !showProcesses {
                Text(cpuPercent(monitor.appCPU.current[row.id])).frame(width: 55, alignment: .trailing)
                    .help("코어 1개 기준 100%, 하위 프로세스 포함")
            }
            Text(row.group.map { "\($0.members.count)개" } ?? memoryText(row.process.peak))
                .frame(width: showProcesses ? 89 : 52, alignment: .trailing).foregroundStyle(.secondary)
            Text(row.delta.map(memoryChangeText) ?? (monitor.baseline == nil ? "—" : "신규"))
                .frame(width: 90, alignment: .trailing).foregroundStyle((row.delta ?? 0) > 0 ? Ink.clay : .secondary)
            Text(memoryText(row.bytes)).fontWeight(.semibold).frame(width: 82, alignment: .trailing)
            Button {
                if let group = row.group { model.appFocus = AppFocus(group) }
                else { details = row }
            } label: { Image(systemName: "info.circle") }
                .buttonStyle(.plain).frame(width: 16).help("자세히 보기").accessibilityLabel(row.name + " 자세히 보기")
            if let group = row.group {
                let allowed = group.canQuit(protected: monitor.protected)
                Button {
                    monitor.protect(group.app.bundle, name: allowed ? group.app.name : nil)
                    checked.subtract(monitor.groups.filter { $0.app.bundle == group.app.bundle }.map(\.id))
                } label: { Image(systemName: allowed ? "shield" : "shield.fill").foregroundStyle(Ink.accent) }
                    .buttonStyle(.plain).frame(width: 16).disabled(!group.app.manageable)
                    .help(group.app.manageable ? (allowed ? "종료 보호" : "보호 해제") : "종료할 수 없는 앱")
                    .accessibilityLabel(allowed ? "종료 보호" : "보호 해제")
                Menu {
                    Button("Finder에서 보기") { reveal(group.app.url) }
                    Divider()
                    Button("종료…") { review = MemoryReview(groups: [group], force: false) }.disabled(!allowed || monitor.quitting)
                    Button("강제 종료…", role: .destructive) { review = MemoryReview(groups: [group], force: true) }
                        .disabled(!allowed || monitor.quitting)
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize().frame(width: 16).accessibilityLabel(row.name + " 메뉴")
            }
        }.font(.callout.monospacedDigit()).lineLimit(1).frame(height: showProcesses ? 34 : 43)
            .padding(.horizontal, 15).background(checked.contains(row.id) ? Ink.active : Color.clear)
    }
}

private struct MemoryDetails: View {
    let row: MemoryRow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name).font(.title2.bold()).lineLimit(1)
                    Text("PID " + String(row.id.pid) + "  ·  상위 PID " + String(row.process.parent) + "  ·  " + memoryText(row.bytes)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("상세 정보를 열었을 때의 측정값입니다. 상주 메모리는 공유 영역을 포함할 수 있습니다.").font(.caption).foregroundStyle(.secondary)
            ProcessTable(processes: [row.process]).padding(.horizontal, 14).panelStyle()
        }.padding(22).frame(width: 630, height: 200)
    }
}

struct ProcessTable: View {
    let processes: [MemoryProcess]
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(processes) { process in
                        HStack {
                            Text(process.name).lineLimit(1).truncationMode(.middle)
                            Text(String(process.id.pid)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(memoryText(process.resident)).frame(width: 88, alignment: .trailing)
                            Text(memoryText(process.peak)).frame(width: 88, alignment: .trailing)
                            Text(memoryText(process.bytes)).frame(width: 88, alignment: .trailing)
                        }.font(.callout.monospacedDigit()).padding(.vertical, 6)
                    }
                } header: {
                    HStack {
                        Text("프로세스"); Spacer()
                        Text("상주 메모리").frame(width: 88, alignment: .trailing)
                        Text("실행 후 최대").frame(width: 88, alignment: .trailing)
                        Text("사용 중").frame(width: 88, alignment: .trailing)
                    }.listHeader()
                }
            }
        }
    }
}

struct MemoryQuitSheet: View {
    let plan: MemoryReview
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(plan.force ? "앱을 강제 종료할까요?" : "선택한 앱을 종료할까요?").font(.title2.bold())
            if plan.force {
                Text("저장하지 않은 작업이 사라질 수 있습니다. 강제 종료는 되돌릴 수 없습니다.")
                    .foregroundStyle(Ink.clay).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("작업을 먼저 저장하세요. 앱에서 저장 여부를 묻거나 종료를 취소할 수 있습니다.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(plan.groups) { group in
                        HStack {
                            AppLogo(url: group.app.url, size: 23)
                            Text(group.app.name).lineLimit(1)
                            Text("PID " + String(group.id.pid)).foregroundStyle(.secondary).font(.caption)
                            Spacer()
                            Text(memoryText(group.bytes)).monospacedDigit()
                        }
                    }
                }
            }.frame(height: min(185, CGFloat(plan.groups.count) * 34))
            Text("실제로 늘어나는 메모리는 표시된 사용량과 다를 수 있습니다.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(plan.force ? "강제 종료" : "앱 \(plan.groups.count)개 종료", role: .destructive) { confirm() }
            }
        }.padding(22).frame(width: 475)
    }
}

/// Quits the selected installed copy through the same review as the memory list.
struct AppQuitButton: View {
    let app: MacApp
    @EnvironmentObject private var memory: MemoryMonitor
    @HouseState private var waiting = false
    @HouseState private var review: MemoryReview?
    var body: some View {
        Button(waiting ? "실행 확인 중…" : "앱 종료…") {
            waiting = true
            memory.display(.quit, visible: true) // This page shows no usage, and the last app list may be from another page.
        }.buttonStyle(ActionStyle()).controlSize(.small).disabled(waiting || memory.quitting)
            .help("PID와 시작 시각을 다시 확인한 뒤 종료를 요청합니다")
            .onChange(of: memory.refreshing) { _, busy in
                guard waiting, !busy else { return }
                waiting = false
                let focus = AppFocus(app), listed = memory.processes != nil
                let groups = memory.groups.filter { focus.matches($0) && $0.canQuit(protected: memory.protected) }
                memory.display(.quit, visible: false)
                if !groups.isEmpty { review = MemoryReview(groups: groups, force: false) }
                else {
                    memory.result = Notice(title: "종료할 수 없음", detail: app.name + "\n" +
                        (listed ? focus.refusal(AppFocus.launches(), protected: memory.protected.contains(app.bundle)) :
                            "실행 중인 앱 목록을 읽지 못했습니다. 잠시 후 다시 시도하세요."))
                }
            }
            .onDisappear { memory.display(.quit, visible: false) }
            .sheet(item: $review) { plan in
                MemoryQuitSheet(plan: plan) {
                    review = nil
                    memory.quit(plan)
                }
            }
    }
}
