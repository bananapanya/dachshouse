import SwiftUI

enum DiagnosisTab: String, CaseIterable {
    case records = "진단 기록", tracking = "메모리 추적", reports = "오류 기록"
}

struct DiagnosisView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    private var log: Diagnostics { memory.diagnostics }
    private var pressure: MemoryPressure { memory.reading?.pressure ?? .unknown }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PageTitle(title: Page.diagnosis.rawValue)
                Spacer()
                ActivityMonitorButton()
            }
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    if let run = log.run {
                        Text("진단 중  ·  \(min(run.seconds, 30)) / 30초").font(.headline.monospacedDigit())
                        Meter(fraction: Double(run.seconds) / 30, color: Ink.accent)
                        Text("화면을 바꿔도 측정이 계속됩니다.").font(.caption)
                    } else {
                        Text("메모리 압력 " + pressure.label + (log.load.sustained ? "  ·  CPU 부하 지속" : ""))
                            .font(.title3.bold())
                        Text("CPU " + cpuPercent(memory.cpu?.busy) + (memory.hardware?.gpu.map { "   ·   GPU " + cpuPercent($0) } ?? "") +
                             "   ·   발열 " + ProcessInfo.processInfo.thermalState.label +
                             "   ·   스왑 " + memoryText(memory.reading?.swapUsed))
                            .monospacedDigit()
                        if !log.rising.isEmpty { Text("메모리가 계속 늘어난 앱 \(log.rising.count)개").font(.caption.bold()) }
                    }
                }
                Spacer()
                if log.run == nil {
                    Button { model.diagnosisTab = .records; memory.startDiagnosis() } label: { Text("30초 진단 시작") }
                        .buttonStyle(ActionStyle(primary: true))
                } else {
                    Button("진단 중지") { memory.cancelDiagnosis() }.buttonStyle(ActionStyle())
                }
            }.heroStyle()
            HStack {
                Picker("진단 보기", selection: $model.diagnosisTab) {
                    ForEach(DiagnosisTab.allCases, id: \.self) { tab in
                        Text(tab == .tracking ? tab.rawValue + " \(log.tracked.count)" : tab.rawValue).tag(tab)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if model.diagnosisTab == .reports {
                    RefreshButton(busy: model.reportsBusy) { model.refreshReports() }
                } else if model.diagnosisTab == .tracking {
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
            switch model.diagnosisTab {
            case .records: records
            case .tracking: trackedApps
            case .reports: ReportsView(model: model)
            }
        }.padding(26)
            .onAppear {
                memory.display(.diagnosis, visible: true)
                if model.diagnosisTab == .reports { model.refreshReports() }
            }
            .onChange(of: model.diagnosisTab) { _, tab in if tab == .reports { model.refreshReports() } }
            .onDisappear { memory.display(.diagnosis, visible: false) }
    }

    @ViewBuilder private var records: some View {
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
                        Text("진단 기록 없음").font(.headline)
                        Text("메모리 압력 상승, 1분 이상 지속된 CPU 부하, 스왑 급증을 기록합니다.")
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
        Text("이번 실행에서 최근 24시간, 최대 32건까지 보관합니다.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var trackedApps: some View {
        if let error = memory.alertError { Text(error).font(.caption).foregroundStyle(Ink.clay) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                let rows = log.watching + log.rising.filter { !log.tracked.contains($0.id) }
                if rows.isEmpty {
                    EmptyBlock(icon: "chart.line.uptrend.xyaxis", title: "추적할 앱을 선택하세요",
                               message: "창을 가려도 측정합니다. 추적 중인 앱을 종료하면 추적도 끝납니다.")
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
        Text("최대 2시간 기록 · 약 15분간 3개 구간에서 연속 증가하고 총 256MB 이상, 20% 이상 늘면 표시합니다. 이것만으로 메모리 누수라고 볼 수는 없습니다.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
