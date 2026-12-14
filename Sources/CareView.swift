import SwiftUI
import ServiceManagement

struct CareView: View {
    @ObservedObject var model: HouseModel
    @ObservedObject var center: CareCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: "Mac 관리", subtitle: "한 주의 변화를 살펴보고 필요한 항목만 점검하세요.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(CareSection.allCases, id: \.self) { item in
                    let active = item == center.section
                    Button { center.section = item } label: {
                        HStack(spacing: 7) {
                            Image(systemName: item.icon).frame(width: 20)
                            Text(item.rawValue).font(.system(size: 13, weight: .semibold))
                            Spacer(minLength: 0)
                            if center.busy.contains(item) { ProgressView().controlSize(.mini) }
                        }.padding(.horizontal, 11).frame(height: 36)
                            .foregroundStyle(active ? Color.white : Ink.accent)
                            .background(active ? Ink.walnut : Ink.card, in: RoundedRectangle(cornerRadius: 9))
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
            Text(title).font(.system(size: 17, weight: .bold))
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
            CareHint("실행 중 관찰한 값이에요. 배터리는 잠자기와 전원 연결을 제외하고 하루 30분 이상 측정한 경우, 여유 공간은 그날 첫 측정과 마지막 측정을 비교해요. 기록이 부족하면 —로 표시해요.")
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
        }.font(.caption).help("Time Machine에서 확인한 최근 완료 시각이에요. 선택한 파일이 백업됐다는 뜻은 아니에요.")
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
                CareHint(dayTime(status.date) + " 확인 · 권한 또는 연결 상태에 따라 완료 시각이 보이지 않을 수 있어요.")
            }
            if let message = center.backupMessage { Text(message).foregroundStyle(Ink.clay) }
            CareHint("최근에 백업했어도 개별 파일이 포함됐는지는 복원 화면에서 확인하세요. 백업을 시작하면 저장 장치와 네트워크를 사용할 수 있어요.")
            HStack {
                Button("지금 백업…") { confirm = true }.buttonStyle(ActionStyle())
                    .disabled(center.busy.contains(.backup) || center.backup?.destinations?.isEmpty != false)
                Button("백업에서 복원…") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Time Machine.app")) }
                    .buttonStyle(ActionStyle())
                Link("Time Machine 설정", destination: URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!)
            }
        }.alert("Time Machine 백업을 시작할까요?", isPresented: $confirm) {
            Button("취소", role: .cancel) {}
            Button("백업 요청") { center.checkBackup(startBackup: true) }
        } message: { Text("macOS에 설정된 대상에 백업을 요청해요. 완료 여부는 백업 확인으로 다시 살펴보세요.") }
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
                Meter(fraction: Double(point.free) / Double(point.total), color: Ink.accent)
                if Double(point.free) / Double(point.total) <= Double(target) / 100 {
                    Text("여유 공간이 이미 \(target)% 이하예요.").foregroundStyle(Ink.clay)
                } else if let forecast = SpaceForecast(history: model.history.points, latest: point, threshold: target, now: Date()) {
                    Text("하루 약 \(diskText(forecast.dailyLoss)) 감소  ·  \(target)%까지 약 \(forecast.days)일").font(.headline)
                    CareHint(dayTime(forecast.start) + "부터 측정한 추세가 이어질 경우의 예상이에요.")
                } else {
                    CareHint("최근 7일 중 최소 3일에 걸쳐 여유 공간이 꾸준히 줄면 \(target)%에 도달할 시점을 예상해요.")
                }
            } else { CareHint("디스크 용량을 확인할 수 없어요.") }
            CareHint("앱 실행 중 용량을 확인할 때 알려 드려요. 기준보다 2%p 이상 회복되면 다시 알릴 수 있어요. 폴더는 자동으로 검사하지 않아요.")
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
            CareHint("시동 볼륨과 Finder에 보이는 로컬 볼륨을 확인해요. 여유 공간 변화는 같은 볼륨의 직전 조회와 비교해요. 공간을 공유하는 볼륨은 합산하지 마세요.")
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
                    Text("S.M.A.R.T. " + (drive.smart ?? "확인 불가"))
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
            if center.driveLog.changes.isEmpty { CareHint("볼륨이 연결되거나 해제되면 여기에 표시해요.") }
            ForEach(center.driveLog.changes) { change in
                LabeledContent(change.name, value: dayTime(change.date) + (change.mounted ? "  연결" : "  해제"))
            }
        }
    }
}
