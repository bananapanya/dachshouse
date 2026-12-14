import SwiftUI
import ServiceManagement

struct UpdatePanel: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter
    @HouseState private var search = ""
    @HouseState private var channel: Channel?
    @HouseState private var copied: String?

    var body: some View {
        CareCard {
            CareAction(title: "설치 앱 업데이트", button: "앱 목록 확인", busy: center.busy.contains(.updates)) {
                center.checkUpdates(model.layout)
            }
            CareHint("설치된 버전과 출처를 이 Mac에서 확인해요. App Store 버전 조회는 선택한 앱의 번들 ID를 Apple에 보내요. Homebrew는 로컬 카탈로그와 비교하며 네트워크를 사용할 수 있어요.")
            if let report = center.updates {
                HStack {
                    TextField("앱 검색", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 190)
                    Picker("설치 출처", selection: $channel) {
                        Text("모든 출처").tag(Channel?.none)
                        ForEach(Channel.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.labelsHidden().fixedSize()
                    Spacer()
                    if report.apps.contains(where: { $0.source.cask != nil }) {
                        Button("Homebrew 확인", action: center.checkHomebrew).disabled(center.busy.contains(.updates))
                    }
                    Button("App Store") { NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!) }
                }
                let filtered = report.apps.filter { (channel == nil || $0.source.channel == channel) &&
                    (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
                Text(dayTime(report.date) + " 목록  ·  \(filtered.count)개").font(.caption).foregroundStyle(.secondary)
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { app in
                        Divider()
                        HStack(spacing: 10) {
                            AppLogo(url: app.url, size: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name).font(.headline).lineLimit(1).help(shortPath(app.url))
                                Text(app.source.channel.rawValue + "  ·  설치 " + app.version).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            update(app, report: report)
                        }.padding(.vertical, 9)
                    }
                }
            }
        }
    }

    @ViewBuilder private func update(_ app: MacApp, report: UpdateCheck) -> some View {
        switch app.source.channel {
        case .system:
            Link("소프트웨어 업데이트", destination: URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
        case .store:
            if let version = center.storeVersions[app.id] {
                Text(version == app.version ? "버전 일치" : "스토어 " + version).font(.callout)
            }
            Button("Apple에 버전 조회") { center.checkStore(app) }.disabled(center.busy.contains(.updates))
        case .brew:
            if let cask = app.source.cask {
                if let version = report.versions[cask.prefix]?[cask.token] {
                    Text("업데이트 " + version).foregroundStyle(Ink.clay)
                    if let command = UpdateCheck.upgradeCommand(cask) {
                        Button(copied == app.id ? "복사됨" : "업데이트 명령 복사") {
                            NSPasteboard.general.clearContents()
                            if NSPasteboard.general.setString(command, forType: .string) { copied = app.id }
                        }.help(command)
                    }
                } else {
                    Text(report.failed.contains(cask.prefix) ? "조회 실패" :
                            report.versions[cask.prefix] == nil ? "Homebrew 확인 필요" : "업데이트 목록에 없음")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        default:
            Text("앱 메뉴나 제작사에서 확인").font(.callout).foregroundStyle(.secondary)
            Button("Finder에서 보기") { reveal(app.url) }
        }
    }
}

struct StartupPanel: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter
    @EnvironmentObject private var memory: MemoryMonitor
    var body: some View {
        CareCard {
            HStack {
                Text("시작 후 60초").font(.title3.bold())
                Spacer()
                if memory.startup?.active == true {
                    Button("중지", action: memory.stopStartup).buttonStyle(ActionStyle())
                } else {
                    Button("지금 측정") { model.refreshLogin(); memory.startStartup() }.buttonStyle(ActionStyle(primary: true))
                }
            }
            Toggle("DachsHouse를 열 때마다 60초 측정", isOn: Binding(get: { center.measureAtLaunch }, set: center.setLaunchMeasurement))
            HStack {
                Toggle("로그인할 때 DachsHouse 열기", isOn: Binding(get: {
                    center.loginState == .enabled || center.loginState == .requiresApproval
                }, set: center.setLogin)).disabled(center.busy.contains(.startup))
                if center.loginState == .requiresApproval { Text("승인 필요").foregroundStyle(Ink.clay) }
                Spacer()
                Button("로그인 항목 설정") { SMAppService.openSystemSettingsLoginItems() }
            }
            CareHint("두 설정을 켜면 로그인 후 DachsHouse가 시작된 시점부터 측정해요. 코어 하나의 50% 이상을 사용한 시간을 합산해요. 등록 여부만으로 실행 원인을 알 수는 없어요.")
            if let session = memory.startup {
                let label = session.interrupted ? "중단" : session.active ? "측정 중" : "완료"
                Text("\(label)  ·  \(session.elapsed)초  ·  \(session.samples)회  ·  " + dayTime(session.start)).font(.headline)
                if session.active { ProgressView(value: min(1, Double(session.elapsed) / 60)) }
                if model.login.partial { CareHint("로그인 항목 일부만 확인했어요.") }
                if session.rows.isEmpty && !session.active { CareHint("비교할 앱을 확인하지 못했어요.") }
                ForEach(session.rows) { row in
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.name).font(.headline).lineLimit(1).help(shortPath(URL(fileURLWithPath: row.path)))
                            Text(row.loginState(model.login.rows)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(row.peak == nil ? "—" : "\(Int(row.busySeconds.rounded()))초 부하")
                        Text("최고 " + cpuPercent(row.peak)).frame(width: 94, alignment: .trailing)
                        Text(memoryText(row.latest) + " (" + memoryChangeText(row.latest - row.first) + ")")
                            .frame(width: 189, alignment: .trailing)
                    }.font(.callout).monospacedDigit()
                }
            }
            Button("백그라운드에서 확인") { model.backgroundTab = .login; model.switchPage(.background) }
                .buttonStyle(ActionStyle())
        }.onAppear { center.readLogin() }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in center.readLogin() }
    }
}

struct QualityPanel: View {
    @ObservedObject var center: CareCenter
    @EnvironmentObject private var network: NetworkMonitor
    @HouseState private var confirm = false
    var body: some View {
        CareCard {
            CareAction(title: "인터넷 품질", button: "측정 시작…", busy: center.busy.contains(.network)) { confirm = true }
            CareHint("macOS의 networkQuality로 인터넷 응답 지연과 양방향 속도를 측정해요. 데이터가 많이 전송될 수 있어요.")
            if let sample = center.quality {
                HStack {
                    metric("유휴 지연", sample.latency, "ms")
                    metric("응답성", sample.responsiveness, "RPM")
                    metric("다운로드", sample.down.map { $0 / 1e6 }, "Mbps")
                    metric("업로드", sample.up.map { $0 / 1e6 }, "Mbps")
                }
                CareHint(dayTime(sample.date) + " 측정 · RPM은 부하가 걸린 상태에서 1분 동안 가능한 왕복 횟수예요.")
            }
        }.alert("인터넷 품질을 측정할까요?", isPresented: $confirm) {
            Button("취소", role: .cancel) {}
            Button("측정") { center.checkNetwork() }
        } message: { Text("외부 서버와 데이터를 주고받아요. 핫스팟이나 종량제 연결에서는 요금이 발생할 수 있어요.") }
        CareCard {
            HStack {
                Text("측정 중 누적 전송량").font(.headline)
                Spacer()
                Button("누적값 초기화", action: network.resetTotals)
            }
            if network.history.seconds > 0 {
                Text("수신 " + bytes(network.history.received) + "   ·   송신 " + bytes(network.history.sent) +
                     "   ·   \(Int(network.history.seconds))초 측정").font(.title3.monospacedDigit())
            }
            CareHint("이번 실행에서 속도를 측정한 시간만 합산해요. 로컬 전송량과 품질 검사 트래픽이 포함될 수 있어요.")
        }.background(WindowVisibility { network.display(.quality, visible: $0) })
            .onDisappear { network.display(.quality, visible: false) }
    }
    private func bytes(_ value: Double) -> String {
        guard let amount = Int64(exactly: value.rounded()) else { return "—" }
        return diskText(amount)
    }
    private func metric(_ label: String, _ value: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.1f", $0) + " " + unit } ?? "—").font(.headline.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ToolsPanel: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter
    var body: some View {
        CareCard {
            CareAction(title: "개발 도구별 사용량", button: "측정 시작", busy: center.busy.contains(.developer)) {
                center.checkTools(model.layout)
            }
            CareHint("현재 계정의 앱과 프로세스, Docker 가상 디스크, Xcode 빌드 캐시, Node 의존성·캐시와 AI 세션 폴더를 읽어요. 프로젝트가 많으면 시간이 걸릴 수 있어요.")
            if let date = center.toolDate { Text(dayTime(date) + " 측정").font(.caption).foregroundStyle(.secondary) }
            ForEach(center.tools ?? []) { tool in
                Divider()
                let measured = tool.folders.compactMap(\.1)
                let partial = measured.contains(where: \.partial)
                DisclosureGroup {
                    ForEach(tool.folders, id: \.0) { url, value in
                        HStack {
                            Text(shortPath(url)).lineLimit(1).truncationMode(.middle).help(url.path)
                            Spacer()
                            Text(value?.text ?? "없음 또는 확인 불가")
                            if value != nil { Button("보기") { reveal(url) } }
                        }.font(.caption).padding(.vertical, 4)
                    }
                } label: {
                    HStack {
                        Text(tool.name).font(.headline).frame(width: 72, alignment: .leading)
                        Text(tool.processes.map { $0 > 0 ? "프로세스 \($0)개" : "실행 미확인" } ?? "조회 실패")
                        Spacer()
                        Text("메모리 " + memoryText(tool.memory))
                        Spacer()
                        Text("디스크 " + (measured.isEmpty ? "—" : diskText(measured.reduce(0) { $0 + $1.bytes }) + (partial ? "+" : "")))
                    }.font(.callout).monospacedDigit()
                }
            }
            HStack {
                Button("빌드 캐시") { model.switchPage(.dev) }.buttonStyle(ActionStyle())
                Button("AI 저장 공간") { model.switchPage(.agents) }.buttonStyle(ActionStyle())
            }
            CareHint("프로세스는 확인 가능한 앱과 실행 이름 기준이에요. 폴더별 실측값이며 모두 지울 수 있는 용량은 아니에요.")
        }
    }
}
