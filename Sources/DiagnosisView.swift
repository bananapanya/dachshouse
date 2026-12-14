import SwiftUI

struct DiagnosisView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @HouseState private var tracking = false
    private var log: Diagnostics { memory.diagnostics }
    private var pressure: MemoryPressure { memory.reading?.pressure ?? .unknown }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PageTitle(title: "Mac 진단", subtitle: "느려진 시각의 기록을 보거나 지금부터 30초 동안 측정하세요.")
                Spacer()
                ActivityMonitorButton()
            }
            HStack(spacing: 20) {
                PoseArt(pose: log.run != nil ? .sniff : log.load.sustained ? .run : pressure == .normal ? .rest : .listen,
                        height: 68).frame(width: 123)
                VStack(alignment: .leading, spacing: 8) {
                    if let run = log.run {
                        Text("진단 중  ·  \(min(run.seconds, 30)) / 30초").font(.headline.monospacedDigit())
                        Meter(fraction: Double(run.seconds) / 30, color: Ink.accent)
                        Text("다른 화면을 보셔도 측정은 계속돼요.").font(.caption)
                    } else {
                        Text("메모리 압력 " + pressure.label + (log.load.sustained ? "  ·  CPU 부하 지속" : ""))
                            .font(.title3.bold())
                        Text("CPU " + cpuPercent(memory.cpu?.busy) + "   ·   발열 " + ProcessInfo.processInfo.thermalState.label +
                             "   ·   스왑 " + memoryText(memory.reading?.swapUsed))
                            .monospacedDigit()
                        if !log.rising.isEmpty { Text("메모리가 지속적으로 늘어난 앱 \(log.rising.count)개").font(.caption.bold()) }
                    }
                }
                Spacer()
                if log.run == nil {
                    Button { tracking = false; memory.startDiagnosis() } label: { Label("30초 정밀 진단", systemImage: "waveform.path.ecg") }
                        .buttonStyle(ActionStyle(primary: true))
                } else {
                    Button("진단 중지") { memory.cancelDiagnosis() }.buttonStyle(ActionStyle())
                }
            }.padding(17).foregroundStyle(Ink.heroText)
                .background(LinearGradient(colors: [Ink.heroStart, Ink.heroEnd], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 16))
            HStack {
                Picker("진단 보기", selection: $tracking) {
                    Text("진단 기록").tag(false)
                    Text("메모리 추적 \(log.tracked.count)").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Spacer()
                if tracking {
                    Toggle("지속 증가 알림", isOn: Binding(get: { memory.growthAlerts }, set: { on in
                        Task { await memory.enableGrowthAlerts(on) }
                    })).toggleStyle(.switch).controlSize(.small)
                    Menu("추적할 앱 선택") {
                        ForEach(memory.groups.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }) { group in
                            Button((log.tracked.contains(group.id) ? "✓ " : "") + group.app.name + " · \(group.id.pid)") {
                                memory.track(group)
                            }
                        }
                    }.fixedSize().disabled(memory.groups.isEmpty)
                } else if !log.events.isEmpty {
                    Button("기록 지우기") { memory.clearDiagnostics() }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            if tracking { trackedApps } else { reports }
        }.padding(26)
            .onAppear { memory.display(.diagnosis, visible: true) }
            .onDisappear { memory.display(.diagnosis, visible: false) }
    }

    @ViewBuilder private var reports: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                let growth = log.recentGrowth.prefix(3)
                if !growth.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("최근 30분 안에 메모리가 늘어난 앱").font(.headline)
                        ForEach(growth) { trace in
                            Button { model.appFocus = trace.focus } label: {
                                HStack {
                                    AppLogo(url: trace.focus.url, size: 22)
                                    Text(trace.focus.name).lineLimit(1)
                                    Spacer()
                                    Text(dayTime(trace.recentStart.date) + "부터").font(.caption).foregroundStyle(.secondary)
                                    Text(memoryChangeText(trace.recentChange)).monospacedDigit().foregroundStyle(Ink.clay)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(16).panelStyle()
                }
                if log.events.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("아직 기록된 변화가 없어요", systemImage: "clock").font(.headline)
                        Text("압력이 높아지면 그 순간의 메모리 상위 앱을 기록해요. 측정 중 CPU 부하가 1분 이상 지속되거나 스왑이 빠르게 늘어도 기록해요.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panelStyle()
                }
                ForEach(log.events) { event in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(event.title).font(.headline)
                            Spacer()
                            Text(dayTime(event.date)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(event.detail).font(.callout).foregroundStyle(.secondary)
                        ForEach(event.apps) { app in
                            Divider()
                            Button { model.appFocus = app.focus } label: {
                                HStack(spacing: 10) {
                                    AppLogo(url: app.focus.url, size: 23)
                                    Text(app.focus.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if let value = app.cpu { Text("CPU " + cpuPercent(value)) }
                                    if let delta = app.change {
                                        Text(memoryChangeText(delta)).foregroundStyle(delta > 0 ? Ink.clay : .secondary)
                                    }
                                    Text(memoryText(app.bytes)).fontWeight(.semibold).frame(width: 86, alignment: .trailing)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.monospacedDigit().contentShape(Rectangle())
                            }.buttonStyle(.plain).help("기록 당시와 같은 실행의 현재 상태 보기")
                        }
                    }.padding(16).panelStyle()
                }
            }
        }
        Text("기록은 이번 실행 중 최근 24시간만 남아요. 30초 진단은 메모리 변화와 앱별 최고 CPU를 보여 줘요. 함께 관찰된 앱이 원인이라고 단정할 수는 없어요.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var trackedApps: some View {
        if let error = memory.alertError { Text(error).font(.caption).foregroundStyle(Ink.clay) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                let rows = log.watching + log.rising.filter { !log.tracked.contains($0.id) }
                if rows.isEmpty {
                    EmptyBlock(icon: "chart.line.uptrend.xyaxis", title: "추적할 앱을 선택하세요",
                               message: "선택한 앱은 창을 가려도 측정해요. 앱을 다시 실행하면 추적을 새로 시작하세요.")
                        .frame(maxWidth: .infinity).padding(24).panelStyle()
                }
                ForEach(rows) { trace in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Button { model.appFocus = trace.focus } label: {
                                HStack {
                                    AppLogo(url: trace.focus.url, size: 24)
                                    Text(trace.focus.name).font(.headline).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.caption)
                                }
                            }.buttonStyle(.plain)
                            if trace.rising { Text("지속 증가").font(.caption.bold()).foregroundStyle(Ink.clay) }
                            Spacer()
                            Text(memoryText(trace.latest.bytes)).monospacedDigit()
                            if log.tracked.contains(trace.id) {
                                Button("추적 중지") { memory.untrack(trace.id) }
                            } else if let group = memory.groups.first(where: { $0.id == trace.id }) {
                                Button("추적 시작") { memory.track(group) }
                            }
                        }
                        TrendLine(points: trace.points.map { ($0.date, Double($0.bytes)) }, color: Ink.colors[0], duration: 7200, gap: 150)
                            .frame(height: 48)
                        if let first = trace.points.first {
                            HStack {
                                Text(dayTime(first.date) + "  ·  " + memoryText(first.bytes))
                                Spacer()
                                Text("최근 30분 내 변화  " + memoryChangeText(trace.recentChange))
                            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }.padding(14).panelStyle()
                }
            }
        }
        Text("선택한 앱은 최대 2시간의 추이를 보관해요. 15분 이상 여러 구간에서 256MB 이상, 처음보다 20% 이상 늘면 표시해요. 지속적인 증가만으로 메모리 누수를 확정할 수 없어요.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
