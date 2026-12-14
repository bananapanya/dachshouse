import SwiftUI

struct BackgroundView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @HouseState private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle(title: "백그라운드", subtitle: "로그인 설정, 현재 실행 중인 프로세스, 잠자기 요청을 따로 확인하세요.")
                Spacer()
                Link(destination: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) {
                    Label("로그인 항목 설정", systemImage: "arrow.up.right")
                }.font(.callout)
                Button(action: refresh) { Label("새로 고침", systemImage: "arrow.clockwise") }
                    .buttonStyle(ActionStyle()).disabled(model.backgroundTab == .login && model.loginBusy)
            }
            HStack {
                Picker("백그라운드 보기", selection: $model.backgroundTab) {
                    ForEach(BackgroundTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 335)
                Spacer()
                if model.backgroundTab != .sleep {
                    TextField("이름 검색", text: $search).textFieldStyle(.roundedBorder).frame(width: 190)
                }
            }
            switch model.backgroundTab {
            case .login: login
            case .running: running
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
                Label("macOS 목록을 읽지 못했어요. 사용자 에이전트만 표시해요. 전체 목록은 로그인 항목 설정에서 확인하세요.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(Ink.clay)
            } else if let date = model.login.date {
                Text(dayTime(date) + " 확인  ·  이번 실행에서 직전에 확인한 전체 목록과 비교해요.").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if items.isEmpty && !model.loginBusy { Text("표시할 항목이 없어요.").foregroundStyle(.secondary).padding(30) }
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
            Text("등록 앱과 에이전트는 필요할 때만 실행될 수 있어요. macOS의 상위 앱 정보나 실행 경로로 소유 앱을 연결하고, 실행 여부는 확인한 경로가 일치할 때만 표시해요.")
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
            Text("가려진 앱과 하위 프로세스가 있는 앱이에요. 부모·자식 관계가 확인된 프로세스만 합산해요.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if groups.isEmpty { Text(memory.refreshing ? "실행 중인 앱 확인 중…" : "조건에 맞는 앱이 없어요.").padding(24) }
                    ForEach(groups) { group in
                        Button { model.appFocus = AppFocus(group) } label: {
                            HStack(spacing: 12) {
                                AppLogo(url: group.app.url, size: 31)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.app.name + (group.app.hidden ? "  ·  가린 앱" : "")).font(.headline).lineLimit(1)
                                    Text(group.members.filter { $0.id != group.id }.prefix(3).map(\.name).joined(separator: " · "))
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
            Text("앱을 누르면 프로세스별 메모리와 위치가 열려요. 앱에 연결되지 않은 프로세스는 메모리 › 내 프로세스에서 확인하세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sleep: some View {
        let rests = model.events.reversed().filter { $0.kind == .sleep && (0...86400).contains(-$0.date.timeIntervalSinceNow) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("현재 잠자기 방지 요청", systemImage: "moon.zzz").font(.headline)
                        Spacer()
                        if let date = model.sleepRequestDate { Text(dayTime(date) + " 확인").font(.caption).foregroundStyle(.secondary) }
                    }
                    if let requests = model.sleepRequests {
                        if requests.isEmpty { Text("확인된 잠자기 방지 요청이 없어요.").foregroundStyle(.secondary) }
                        ForEach(requests) { request in
                            HStack {
                                Text(request.process).lineLimit(1)
                                Text("PID " + String(request.pid)).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(request.title).foregroundStyle(Ink.clay)
                            }
                        }
                    } else { Text("요청을 확인할 수 없어요.").foregroundStyle(.secondary) }
                }.padding(17).panelStyle()
                VStack(alignment: .leading, spacing: 12) {
                    Label("최근 24시간 잠자기", systemImage: "battery.75percent").font(.headline)
                    if rests.isEmpty { Text("앱 실행 중에 잠들었다가 깨어나면 여기에 기록해요.").foregroundStyle(.secondary) }
                    ForEach(rests, id: \.date) { event in
                        HStack {
                            Text((event.start.map(dayTime) ?? "—") + " → " + dayTime(event.date))
                            Spacer()
                            if let a = event.before, let b = event.after {
                                Text("\(a)% → \(b)%").monospacedDigit()
                            } else { Text("잔량 확인 불가").foregroundStyle(.secondary) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(17).panelStyle()
                Text("잠자기 전후 잔량은 Mac 전체의 변화예요. 현재 요청한 프로세스가 당시 배터리를 사용했는지는 알 수 없어요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
