import SwiftUI
import ServiceManagement

struct CareView: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: Page.care.rawValue)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(CareSection.allCases, id: \.self) { item in
                    let active = item == center.section
                    Button { center.section = item } label: {
                        HStack(spacing: 7) {
                            Text(item.rawValue).font(.system(size: 13, weight: active ? .semibold : .regular))
                            Spacer(minLength: 0)
                            if center.busy.contains(item) { ProgressView().controlSize(.mini) }
                        }.padding(.horizontal, 11).frame(height: 32)
                            .foregroundStyle(Ink.accent)
                            .background(active ? Ink.active : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? Ink.accent : .primary.opacity(0.12)))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if let error = center.errors[center.section] { Text(error).font(.callout).foregroundStyle(Ink.clay) }
                    switch center.section {
                    case .week: CareWeekView(model: model, center: center)
                    case .backup: BackupPanel(center: center)
                    case .storage: WarningPanel(model: model, center: center)
                    case .drives: DrivePanel(center: center)
                    case .updates: UpdatePanel(model: model, center: center)
                    case .startup: StartupPanel(model: model, center: center)
                    case .network: QualityPanel(center: center)
                    case .developer: ToolsPanel(model: model, center: center)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.id(center.section)
        }.padding(26)
    }
}

struct CareCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 11, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16).panelStyle()
    }
}

struct CareHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

struct CareAction: View {
    let title: String
    let button: String
    let busy: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            Text(title).font(.system(size: 17, weight: .semibold))
            Spacer()
            Button(busy ? "확인 중…" : button, action: action).buttonStyle(ActionStyle(primary: true)).disabled(busy)
        }
    }
}

private struct CareWeekView: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter

    var body: some View {
        CareCard {
            HStack {
                Text("최근 7일").font(.title3.bold())
                Spacer()
                Button("활동 기록") { model.switchPage(.activity) }.buttonStyle(ActionStyle())
                Button("배터리") { model.switchPage(.battery) }.buttonStyle(ActionStyle())
            }
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("날짜").gridColumnAlignment(.leading)
                    Text("최고 메모리 압력")
                    Text("최고 발열")
                    Text("잔량 감소 / 시간")
                    Text("여유 공간 변화")
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(CareWeek.dates(at: Date()), id: \.self) { date in
                    let day = center.week.days.first { $0.date == date }
                    let thermal = day?.thermal.flatMap(ProcessInfo.ThermalState.init(rawValue:))
                    Divider()
                    GridRow {
                        Text(date.formatted(.dateTime.month().day().weekday())).frame(maxWidth: .infinity, alignment: .leading)
                        Text(day?.pressure?.label ?? "—").frame(maxWidth: .infinity, alignment: .trailing)
                            .foregroundStyle((day?.pressure?.rawValue ?? 0) >= 2 ? Ink.clay : .primary)
                        Text(thermal?.label ?? "—").frame(maxWidth: .infinity, alignment: .trailing)
                            .foregroundStyle(thermal == .serious || thermal == .critical ? Ink.clay : .primary)
                        Text(day?.rate.map { String(format: "%.1f%%p", $0) } ?? "—").frame(maxWidth: .infinity, alignment: .trailing)
                        Text(CareWeek.change(on: date, volumes: model.history.points).map(changeText) ?? "—")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.monospacedDigit()
                }
            }
            CareHint("배터리는 하루 30분 이상 사용한 구간 기준입니다. 여유 공간은 하루 첫 측정과 마지막 측정을 비교합니다. —는 기록 부족입니다.")
        }
    }
}

struct BackupLine: View {
    @ObservedObject var center: CareCenter
    var body: some View {
        HStack {
            Label(center.backup?.summary ?? "백업 상태 미확인", systemImage: "clock.arrow.circlepath")
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            Button(center.busy.contains(.backup) ? "확인 중…" : "백업 확인") { center.checkBackup() }
                .controlSize(.small).disabled(center.busy.contains(.backup))
        }.font(.caption).help("최근 백업 완료 시각입니다. 개별 파일의 포함 여부는 Time Machine에서 확인하세요.")
    }
}

private struct BackupPanel: View {
    @ObservedObject var center: CareCenter
    @HouseState private var confirm = false
    var body: some View {
        CareCard {
            CareAction(title: "Time Machine", button: "백업 확인", busy: center.busy.contains(.backup)) { center.checkBackup() }
            if let status = center.backup {
                Text(status.summary).font(.title2.bold()).foregroundStyle(Ink.accent)
                if let destinations = status.destinations {
                    ForEach(Array(destinations.enumerated()), id: \.offset) { _, target in
                        LabeledContent(target.name, value: target.mounted ? "연결됨" : "마운트 미확인")
                    }
                }
                CareHint(dayTime(status.date) + " 확인 · 권한이나 연결 상태에 따라 완료 시각이 표시되지 않을 수 있습니다.")
            }
            if let message = center.backupMessage { Text(message).foregroundStyle(Ink.clay) }
            CareHint("개별 파일의 백업 여부는 복원 화면에서 확인하세요.")
            HStack {
                Button("지금 백업…") { confirm = true }.buttonStyle(ActionStyle())
                    .disabled(center.busy.contains(.backup) || center.backup?.destinations?.isEmpty != false)
                Button("백업에서 복원…") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Time Machine.app")) }
                    .buttonStyle(ActionStyle())
                QuietLink(title: "Time Machine 설정", destination: URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!)
            }
        }.alert("Time Machine 백업을 시작할까요?", isPresented: $confirm) {
            Button("취소", role: .cancel) {}
            Button("백업 요청") { center.checkBackup(startBackup: true) }
        } message: { Text("설정된 백업 디스크와 네트워크를 사용할 수 있습니다. 끝났는지는 ‘백업 확인’을 눌러 보세요.") }
    }
}

private struct WarningPanel: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter
    var body: some View {
        let target = center.warning.percent == 0 ? 5 : center.warning.percent
        CareCard {
            HStack {
                Text("여유 공간 알림").font(.title3.bold())
                Spacer()
                Picker("여유 공간 기준", selection: Binding(get: { center.warning.percent }, set: { value in
                    Task { await center.configureSpace(value); model.refreshCapacity() }
                })) {
                    ForEach(SpaceWarning.choices, id: \.self) { n in Text(n == 0 ? "끔" : "\(n)% 이하").tag(n) }
                }.labelsHidden().fixedSize().disabled(center.busy.contains(.storage))
                Button("용량 확인") { model.refreshCapacity() }.buttonStyle(ActionStyle())
            }
            if let point = model.disk, point.valid {
                Text(diskText(point.free) + " 남음  ·  " + dayTime(point.date)).font(.headline)
                Meter(fraction: Double(point.free) / Double(point.total), color: Ink.disk)
                if Double(point.free) / Double(point.total) <= Double(target) / 100 {
                    Text("여유 공간 \(target)% 이하").foregroundStyle(Ink.clay)
                } else if let forecast = SpaceForecast(history: model.history.points, latest: point, threshold: target, now: Date()) {
                    Text("하루 약 \(diskText(forecast.dailyLoss)) 감소  ·  \(target)%까지 약 \(forecast.days)일").font(.headline)
                    CareHint(dayTime(forecast.start) + " 이후 감소 추세 기준")
                } else {
                    CareHint("최근 7일 중 줄어드는 추세가 72시간 이상 이어져야 도달일을 예상합니다.")
                }
            } else { CareHint("디스크 용량 확인 불가") }
            CareHint("앱 실행 중에만 알립니다. 한 번 알린 뒤에는 기준보다 2%p 이상 회복돼야 다시 알립니다.")
        }
        SpaceComparisonView(model: model)
        HStack {
            Button("저장 공간") { model.switchPage(.overview) }.buttonStyle(ActionStyle())
            Button("휴지통 확인") { model.switchPage(.trash) }.buttonStyle(ActionStyle())
        }.onAppear { model.refreshCapacityIfStale() }
    }
}

private struct DrivePanel: View {
    @ObservedObject var center: CareCenter
    var body: some View {
        CareCard {
            CareAction(title: "내장·외장 볼륨", button: "디스크 확인", busy: center.busy.contains(.drives), action: center.checkDrives)
            CareHint("같은 볼륨의 직전 측정과 비교합니다. 공간을 공유하는 볼륨의 용량은 합산하지 마세요.")
            ForEach(center.drives ?? []) { drive in
                Divider()
                HStack {
                    Label(drive.name, systemImage: "externaldrive").font(.headline).lineLimit(1)
                    Spacer()
                    Text(drive.category)
                    Text(drive.format ?? "형식 미확인")
                    Text(drive.writable.map { $0 ? "읽기·쓰기" : "읽기 전용" } ?? "쓰기 미확인")
                }
                HStack {
                    Text("S.M.A.R.T. " + drive.smartText).foregroundStyle(drive.failing ? Ink.clay : .primary)
                    Spacer()
                    if let p = drive.capacity, p.valid {
                        Text(diskText(p.free) + " 여유 / " + diskText(p.total))
                        if let delta = center.driveLog.deltas[drive.id] { Text(changeText(delta)) }
                    } else { Text("용량 확인 불가") }
                    Button("열기") { NSWorkspace.shared.open(drive.url) }
                }.font(.callout).monospacedDigit()
            }
            Button("디스크 유틸리티 열기") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")) }
                .buttonStyle(ActionStyle())
        }
        CareCard {
            Text("이번 실행 중 연결 기록").font(.headline)
            if center.driveLog.changes.isEmpty { CareHint("연결 및 해제 기록 없음") }
            ForEach(center.driveLog.changes) { change in
                LabeledContent(change.name, value: dayTime(change.date) + (change.mounted ? "  연결" : "  해제"))
            }
        }
    }
}
