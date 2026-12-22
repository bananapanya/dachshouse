import SwiftUI

extension HouseModel {
    func timeline(_ memory: MemoryMonitor, _ battery: BatteryMonitor, now: Date = Date(), scope: ActivityRow.Scope) -> [ActivityRow] {
        // Reports name apps, so they stay off the dashboard and desktop widgets, which use the latest scope.
        ActivityRow.timeline(memory: memory.history.day, power: battery.points, disk: history.points, events: events,
                             reports: reports?.reports ?? [], now: now, scope: scope)
    }

    /// Selects the tab with this entry, not the one that was open last.
    func selectTab(for row: ActivityRow) {
        if row.category == .sleep { backgroundTab = .sleep }
        if row.destination == .diagnosis { diagnosisTab = row.category == .report ? .reports : .records }
    }
}

struct ActivityView: View {
    @ObservedObject var model: HouseModel
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @HouseState private var category: ActivityRow.Category?
    @HouseState private var hours = 24

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let now = max(clock.date, Date())
            let rows = model.timeline(memory, battery, now: now, scope: .history(hours: hours, category: category))
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageTitle(title: Page.activity.rawValue)
                    Spacer()
                    Picker("기간", selection: $hours) {
                        Text("1시간").tag(1)
                        Text("24시간").tag(24)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                HStack {
                    Picker("종류", selection: $category) {
                        Text("전체").tag(ActivityRow.Category?.none)
                        ForEach(ActivityRow.Category.allCases, id: \.self) { value in
                            Text(value.rawValue).tag(Optional(value))
                        }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Spacer()
                    Text("\(rows.count)건").font(.callout).foregroundStyle(.secondary)
                }
                if rows.isEmpty {
                    EmptyBlock(icon: "clock", title: "최근 \(hours)시간 기록 없음",
                               message: category == .report ? ReportList.note(model.reports) : "DachsHouse가 실행되는 동안의 변화만 기록합니다.", pose: .listen)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                Button {
                                    model.selectTab(for: row)
                                    model.switchPage(row.destination)
                                } label: {
                                    HStack(spacing: 15) {
                                        VStack(alignment: .trailing, spacing: 4) {
                                            Text(row.date.formatted(.dateTime.hour().minute().second())).font(.callout.monospacedDigit())
                                            Text(Calendar.current.isDate(row.date, inSameDayAs: now) ? "오늘" : "어제")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }.frame(width: 90, alignment: .trailing)
                                        Image(systemName: row.category.symbol).foregroundStyle(Ink.accent)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(row.title).font(.headline)
                                            Text(row.detail).font(.callout).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(row.destination.rawValue).font(.caption).foregroundStyle(.secondary)
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }.padding(.horizontal, 16).padding(.vertical, 13).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider().padding(.leading, 158)
                            }
                        }
                    }.panelStyle()
                }
                if category == .thermal {
                    Text("Mac 전체의 발열 단계입니다. CPU 사용률만으로 원인을 판단할 수 없습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if category == .disk || category == .cleanup {
                    Text("여유 공간은 100MB 이상 변할 때 기록합니다. 휴지통으로 옮긴 용량과 다를 수 있습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if category == .report {
                    Text("macOS가 남긴 보고서입니다. DachsHouse를 켜지 않은 동안의 오류도 표시합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(26).onAppear { model.refreshReports() }
        }
    }
}

struct DashboardMenu: View {
    @ObservedObject var model: HouseModel
    let open: (Page) -> Void
    @EnvironmentObject private var memory: MemoryMonitor
    @EnvironmentObject private var battery: BatteryMonitor
    @EnvironmentObject private var network: NetworkMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("내 Mac").font(.title2.bold())
                    Text(model.menuOptions[.dashboard] == .mood ? model.mood(memory: memory, battery: battery).title :
                            "메모리 압력 " + (memory.reading?.pressure.label ?? "확인 중"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                let glyph = model.menuOptions[.dashboard]
                let mood = model.mood(memory: memory, battery: battery)
                Group {
                    if let pet = model.menuOptions.pet(for: .dashboard) {
                        PetPreview(pet: pet, glyph: glyph, mood: mood, age: model.menuOptions.age,
                                   color: model.menuOptions.petInColor(.dashboard))
                    } else {
                        HeaderArtwork(style: glyph.runs ? .runner : (glyph == .mood ? .mood : model.menuOptions.header),
                                      age: model.menuOptions.age, mood: mood, height: 58)
                    }
                }.frame(width: 114, height: 58)
            }
            VStack(spacing: 0) {
                jump(.mac, "CPU", "cpu", cpuPercent(memory.cpu?.busy))
                jump(.memory, "메모리", "memorychip", memoryText(memory.reading?.used))
                jump(.overview, "여유 공간", "internaldrive", DiskMenuValue.free.text(model.disk))
                if battery.hasBattery { jump(.battery, "배터리", "battery.75percent", battery.reading?.levelText ?? "—") }
                jump(.network, "네트워크", "arrow.up.arrow.down", NetworkMenuValue.both.text(network.history.rate))
                jump(.diagnosis, "Mac 진단", "stethoscope", memory.diagnostics.run == nil ? "기록 보기" : "측정 중")
            }.padding(.horizontal, 10).padding(.vertical, 4).panelStyle()
            AwakeRow(awake: model.awake).padding(.horizontal, 10).padding(.vertical, 7).panelStyle()
            HStack {
                Text("최근 활동").font(.headline)
                Spacer()
                Button("전체 보기") { open(.activity) }.buttonStyle(.plain).foregroundStyle(Ink.accent)
            }
            if let row = model.timeline(memory, battery, scope: .latest).first {
                Button {
                    model.selectTab(for: row)
                    open(row.destination)
                } label: {
                    HStack {
                        Image(systemName: row.category.symbol)
                        Text(row.title).lineLimit(1)
                        Spacer()
                        Text((Calendar.current.isDateInToday(row.date) ? "" : "어제 ") + row.date.formatted(.dateTime.hour().minute()))
                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Text("최근 24시간 기록 없음").font(.callout).foregroundStyle(.secondary)
            }
        }.background(WindowVisibility { visible in
            memory.display(.dashboard, visible: visible)
            network.display(.dashboard, visible: visible)
            if visible { model.refreshCapacityIfStale() }
        }).onDisappear {
            memory.display(.dashboard, visible: false)
            network.display(.dashboard, visible: false)
        }
    }

    private func jump(_ page: Page, _ label: String, _ icon: String, _ value: String) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 21).foregroundStyle(Ink.accent)
                Text(label)
                Spacer(minLength: 2)
                Text(value).font(.callout.monospacedDigit().weight(.semibold)).lineLimit(1).minimumScaleFactor(0.76)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
