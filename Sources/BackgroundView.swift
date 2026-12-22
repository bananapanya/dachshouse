import SwiftUI

struct BackgroundView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @HouseState private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: Page.background.rawValue)
                Spacer()
                QuietLink(title: "로그인 항목 설정", destination: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                RefreshButton(busy: (model.backgroundTab == .login && model.loginBusy) || (model.backgroundTab == .ports && model.portsBusy), action: refresh)
            }
            HStack {
                Picker("백그라운드 보기", selection: $model.backgroundTab) {
                    ForEach(BackgroundTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if model.backgroundTab != .sleep {
                    ListSearch(placeholder: model.backgroundTab == .ports ? "포트 번호 또는 이름" : "이름 검색", text: $search).frame(width: 190)
                }
            }
            switch model.backgroundTab {
            case .login: login
            case .running: running
            case .ports: PortList(model: model, search: search)
            case .sleep: sleep
            }
        }.padding(26)
            .onAppear { enter() }
            .onChange(of: model.backgroundTab) { _, _ in search = ""; enter() }
            .onDisappear { memory.display(.background, visible: false) }
    }

    private func enter() {
        memory.display(.background, visible: model.backgroundTab == .running)
        if model.backgroundTab != .running { refresh() }
    }
    private func refresh() {
        switch model.backgroundTab {
        case .login: model.refreshLogin()
        case .running: memory.refresh()
        case .ports: model.refreshPorts()
        case .sleep: model.refreshSleepRequests()
        }
    }

    private var login: some View {
        let items = model.login.rows.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) ||
            $0.owner?.localizedCaseInsensitiveContains(search) == true }
        return VStack(alignment: .leading, spacing: 10) {
            if model.loginBusy {
                HStack { ProgressView().controlSize(.small); Text("macOS 로그인 항목 확인 중…") }
            } else if model.login.partial {
                HStack(spacing: 12) {
                    Label(model.loginFailed ? "등록 항목을 읽지 못했습니다. 관리자 암호 입력을 취소했거나 2분이 지났습니다." :
                            "사용자 에이전트만 표시 중 · macOS에 등록된 로그인 항목은 읽을 때 관리자 암호가 필요합니다.",
                          systemImage: model.loginFailed ? "exclamationmark.triangle" : "info.circle").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("등록 항목 읽기…") { model.refreshLogin(readRegistered: true) }.buttonStyle(ActionStyle(primary: true))
                }
            } else if let date = model.login.date {
                HStack {
                    Text(dayTime(date) + " 확인  ·  직전 전체 목록과 비교" + (model.loginFailed ? "  ·  다시 읽지 못함" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("등록 항목 다시 읽기…") { model.refreshLogin(readRegistered: true) }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Ink.accent)
                        .help("관리자 암호를 입력해야 합니다")
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if items.isEmpty && !model.loginBusy { Text("표시할 항목 없음").foregroundStyle(.secondary).padding(30) }
                    ForEach(items) { item in
                        HStack(spacing: 14) {
                            Image(systemName: "person.crop.circle").foregroundStyle(Ink.accent).frame(width: 24)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                    if model.login.additions.contains(item.id) { Text("새 항목").font(.caption.bold()).foregroundStyle(Ink.clay) }
                                }
                                Text(item.category + (item.owner.map { " · 연결된 앱 " + $0 } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let path = item.executable ?? item.path {
                                    Text(shortPath(URL(fileURLWithPath: path))).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                                }
                            }
                            Spacer()
                            Text(item.state.rawValue).frame(width: 88, alignment: .trailing)
                            Text(item.isRunning(model.loginRunning) ? "실행 중" : "실행 미확인")
                                .foregroundStyle(.secondary).frame(width: 85, alignment: .trailing)
                        }.padding(15)
                        Divider().padding(.leading, 50)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
            Text("실행 경로가 일치하는 항목만 ‘실행 중’으로 표시합니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var running: some View {
        let groups = memory.groups.filter { group in
            (group.app.hidden || group.members.count > 1) && (search.isEmpty ||
                group.app.name.localizedCaseInsensitiveContains(search) ||
                group.members.contains { $0.name.localizedCaseInsensitiveContains(search) })
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("가린 앱 또는 하위 프로세스가 있는 앱 · 하위 프로세스 사용량 포함")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if groups.isEmpty {
                        Text(memory.processes != nil ? (search.isEmpty ? "조건에 맞는 앱 없음" : "검색 결과 없음") :
                                memory.refreshing ? "실행 중인 앱 확인 중…" : "목록 조회 실패 · 다시 시도하세요.")
                            .foregroundStyle(.secondary).padding(24)
                    }
                    ForEach(groups) { group in
                        Button { model.appFocus = AppFocus(group) } label: {
                            HStack(spacing: 12) {
                                AppLogo(url: group.app.url, size: 31)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.app.name + (group.app.hidden ? "  ·  가린 앱" : "")).font(.headline).lineLimit(1)
                                    Text(group.childNames.prefix(3).joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("하위 \(group.members.count - 1)개").font(.caption).foregroundStyle(.secondary)
                                Text("CPU " + cpuPercent(memory.appCPU.current[group.id])).frame(width: 85, alignment: .trailing)
                                Text(memoryText(group.bytes)).frame(width: 80, alignment: .trailing)
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.monospacedDigit().padding(14).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider().padding(.leading, 56)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
            Text("앱에 속하지 않은 프로세스는 메모리 › 내 프로세스에서 확인하세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sleep: some View {
        let rests = model.events.reversed().filter { $0.kind == .sleep && (0...86400).contains(-$0.date.timeIntervalSinceNow) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AwakeCard(awake: model.awake) { model.refreshSleepRequests() }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("현재 잠자기 방지 요청").font(.headline)
                        Spacer()
                        if let date = model.sleepRequestDate { Text(dayTime(date) + " 확인").font(.caption).foregroundStyle(.secondary) }
                    }
                    if let requests = model.sleepRequests {
                        if requests.isEmpty { Text("잠자기 방지 요청 없음").foregroundStyle(.secondary) }
                        ForEach(requests) { request in
                            HStack {
                                Text(request.process).lineLimit(1)
                                Text("PID " + String(request.pid)).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(request.title).foregroundStyle(Ink.clay)
                            }
                        }
                    } else { Text("잠자기 방지 요청 확인 불가").foregroundStyle(.secondary) }
                }.cardStyle()
                VStack(alignment: .leading, spacing: 12) {
                    Text("최근 24시간 잠자기").font(.headline)
                    if rests.isEmpty { Text("잠자기 기록 없음").foregroundStyle(.secondary) }
                    ForEach(rests, id: \.date) { event in
                        HStack {
                            Text((event.start.map(dayTime) ?? "—") + " → " + dayTime(event.date))
                            Spacer()
                            if let a = event.before, let b = event.after {
                                Text("\(a)% → \(b)%").monospacedDigit()
                            } else { Text("잔량 확인 불가").foregroundStyle(.secondary) }
                        }
                    }
                }.cardStyle()
                Text("잠자기 전후의 배터리 잔량은 Mac 전체 기준입니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
