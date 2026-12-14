import SwiftUI

extension WidgetFace {
    var vitals: some View {
        VStack(spacing: 0) {
            let layout = compact ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                let chart = WidgetPlot(series: data.series(.cpu), paint: p, tiny: true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0) {
                            heading(.cpu, label: "전체 CPU")
                            Text(data.value(.cpu)).font(p.number(compact ? 21 : 29))
                                .foregroundStyle(data.warning(.cpu) ? p.alert : p.ink)
                        }
                        if compact { chart.frame(height: 32) }
                    }
                    if !compact { chart.frame(height: 40) }
                }
                VStack(spacing: compact ? 4 : 9) {
                    vital("memorychip", "메모리 압력", data.memory?.pressure.label, warning: data.warning(.memory))
                    vital("thermometer.medium", "발열", data.thermal?.label,
                          warning: data.thermal == .serious || data.thermal == .critical)
                    vital("arrow.left.arrow.right", "스왑", memoryText(data.memory?.swapUsed))
                }
                .padding(compact ? 0 : 10)
                .frame(width: compact ? nil : 167)
                .background(compact ? .clear : p.card, in: RoundedRectangle(cornerRadius: p.corner))
            }.padding(compact ? 12 : 15).frame(maxHeight: .infinity)
            latestActivity.frame(height: WidgetOptions.activityHeight).background(p.recess)
        }
    }

    private func vital(_ symbol: String, _ label: String, _ value: String?, warning: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).frame(width: 14).foregroundStyle(warning ? p.alert : p.secondary).accessibilityHidden(true)
            Text(label).foregroundStyle(p.muted)
            Spacer(minLength: 2)
            Text(value ?? "—").font(p.number(compact ? 11 : 12)).foregroundStyle(warning ? p.alert : p.ink)
        }.font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
    }

    private var latestActivity: some View {
        HStack(spacing: compact ? 6 : 9) {
            Image(systemName: data.latest?.category.symbol ?? "clock.arrow.circlepath")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(p.primary).accessibilityHidden(true)
            if let event = data.latest {
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    HStack(spacing: 3) {
                        Text("최근 활동")
                        if !Calendar.current.isDateInToday(event.date) { Text("어제") }
                        Text(Self.widgetTime(event.date))
                    }.font(.system(size: compact ? 9 : 10, weight: .medium)).foregroundStyle(p.muted)
                    Text(event.title).font(.system(size: compact ? 11 : 12, weight: .bold))
                }
            } else {
                Text("24시간 내 기록 없음").font(.system(size: compact ? 10 : 12, weight: .semibold)).foregroundStyle(p.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(p.muted).accessibilityHidden(true)
        }.padding(.horizontal, compact ? 12 : 16)
    }
}

extension CareWeek {
    // Missing days must keep their places, including days before the app was installed.
    func columns(at now: Date) -> [CareDay] {
        Self.dates(at: now).reversed().map { date in
            days.first { $0.date == date } ?? CareDay(date: date)
        }
    }
}

struct WidgetWeek: View {
    let face: WidgetFace
    @HouseState private var hover: Date?
    private var p: WidgetPaint { face.p }
    private var compact: Bool { face.compact }

    var body: some View {
        let now = Date()
        let days = face.data.week.columns(at: now)
        let selected = days.first { $0.date == hover } ?? days.last
        VStack(alignment: .leading, spacing: compact ? 8 : 6) {
            HStack(spacing: 5) {
                Label("주간 리포트", systemImage: "calendar").font(.system(size: 12, weight: .bold))
                Spacer(minLength: 0)
                Text("일별 최고").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
            }
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Color.clear.frame(height: 15)
                    rowTitle("memorychip", "메모리 압력")
                    rowTitle("thermometer.medium", "발열")
                }.frame(width: compact ? 19 : 84, alignment: .leading)
                ForEach(days) { day in
                    column(day, selected: day.date == selected?.date)
                        .contentShape(Rectangle())
                        .onHover { active in
                            if active { hover = day.date }
                            else if hover == day.date { hover = nil }
                        }
                }
            }
            if let selected { details(selected, today: selected.date == days.last?.date) }
        }.padding(compact ? 12 : 15)
    }

    private func rowTitle(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).frame(width: 15)
            if !compact { Text(title) }
        }.frame(height: 21).font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(p.muted).accessibilityLabel(title)
    }

    private func column(_ day: CareDay, selected: Bool) -> some View {
        let thermal = day.thermal.flatMap(ProcessInfo.ThermalState.init(rawValue:))
        let pressure: Int?
        switch day.pressure {
        case .normal: pressure = 0
        case .warning: pressure = 2
        case .critical: pressure = 3
        default: pressure = nil
        }
        let date = day.date.formatted(.dateTime.month().day())
        let label = date + ", 메모리 압력 " + (day.pressure?.label ?? "기록 없음") + ", 발열 " + (thermal?.label ?? "기록 없음")
        return VStack(spacing: 4) {
            Text(day.date, format: .dateTime.weekday(.narrow))
                .font(.system(size: 11, weight: selected ? .heavy : .medium))
                .foregroundStyle(selected ? p.primary : p.muted).frame(height: 15)
            cell(pressure)
            cell(thermal?.rawValue)
        }
        .padding(.horizontal, compact ? 1.5 : 3).padding(.vertical, 4)
        .background(selected ? p.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func cell(_ level: Int?) -> some View {
        let tone = level == nil ? p.muted : level == 0 ? p.primary : level == 1 ? p.tertiary : p.alert
        let mark = level == nil ? "minus" : level == 0 ? "checkmark" : level == 1 ? "chevron.up" :
            level == 2 ? "exclamationmark" : "exclamationmark.2"
        return Image(systemName: mark).font(.system(size: compact ? 9 : 11, weight: .heavy))
            .foregroundStyle(tone).frame(maxWidth: .infinity).frame(height: 21)
            .background(tone.opacity(level == nil ? 0.06 : 0.17), in: RoundedRectangle(cornerRadius: 5))
    }

    private func details(_ day: CareDay, today: Bool) -> some View {
        let thermal = day.thermal.flatMap(ProcessInfo.ThermalState.init(rawValue:))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if today { Text("오늘").foregroundStyle(p.primary) }
                else { Text(day.date, format: .dateTime.month(.defaultDigits).day()).foregroundStyle(p.primary) }
                Spacer(minLength: 0)
                Text("압력 " + (day.pressure?.label ?? "—"))
                Text("·").foregroundStyle(p.muted)
                Text("발열 " + (thermal?.label ?? "—"))
            }.font(.system(size: compact ? 10 : 12, weight: .bold))
            if !compact {
                HStack(spacing: 5) {
                    Text("시간당 방전 " + (day.rate.map { String(format: "%.1f%%p", $0) } ?? "—"))
                    Spacer(minLength: 2)
                    Text("여유 공간 " + (CareWeek.change(on: day.date, volumes: face.data.diskHistory).map(changeText) ?? "—"))
                }.font(.system(size: 10.5, weight: .medium)).foregroundStyle(p.muted)
            }
        }.padding(.horizontal, compact ? 6 : 10).padding(.vertical, 6)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.corner))
    }
}
