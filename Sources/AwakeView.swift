import SwiftUI

private extension AwakeKeeper {
    var running: Binding<Bool> {
        Binding(get: { self.session != nil }, set: { $0 ? self.start() : self.stop() })
    }
}

private struct AwakeDuration: View {
    @ObservedObject var awake: AwakeKeeper
    var body: some View {
        Picker("유지 시간", selection: $awake.minutes) {
            ForEach(AwakeKeeper.durations, id: \.self) { Text(AwakeKeeper.label($0)).tag($0) }
        }.labelsHidden()
    }
}

/// The whole control, on the sleep tab.
struct AwakeCard: View {
    @ObservedObject var awake: AwakeKeeper
    /// Called after the request to macOS was made or released.
    let changed: () -> Void
    @EnvironmentObject private var battery: BatteryMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("잠자기 방지").font(.headline)
                Spacer()
                Text(awake.status).font(.callout).monospacedDigit()
                    .foregroundStyle(awake.session == nil ? Color.secondary : Ink.accent)
                Toggle("잠자기 방지", isOn: awake.running).labelsHidden().toggleStyle(.switch)
            }
            AwakeDuration(awake: awake).pickerStyle(.segmented)
            HStack(spacing: 18) {
                Toggle("화면도 켜 두기", isOn: $awake.display)
                Spacer()
                if battery.hasBattery {
                    Picker("배터리 사용 중 자동 해제", selection: $awake.floor) {
                        ForEach(AwakeKeeper.floors, id: \.self) { Text($0 == 0 ? "안 함" : "\($0)% 이하").tag($0) }
                    }.fixedSize()
                }
            }.toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 4) {
                if let note = awake.last?.reason.note, let date = awake.last?.date {
                    Text(dayTime(date) + "  ·  " + note).foregroundStyle(Ink.clay)
                }
                Text((battery.hasBattery ? "뚜껑을 덮으면 평소처럼 잠자기에 들어갑니다. " : "") +
                     "발열이 ‘높음’ 이상이면 바로 해제하고, 앱을 종료해도 해제됩니다.").foregroundStyle(.secondary)
            }.font(.caption).fixedSize(horizontal: false, vertical: true)
        }.cardStyle()
            .onChange(of: awake.session) { _, _ in changed() }
            .onChange(of: awake.display) { _, _ in changed() }
    }
}

/// One line for the menu bar popups: on or off, and for how long.
struct AwakeRow: View {
    @ObservedObject var awake: AwakeKeeper
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: awake.session == nil ? "moon.zzz" : "cup.and.saucer.fill")
                    .frame(width: 21).foregroundStyle(Ink.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("잠자기 방지")
                    if awake.session != nil {
                        Text(awake.status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer(minLength: 2)
                AwakeDuration(awake: awake).fixedSize()
                Toggle("잠자기 방지", isOn: awake.running).labelsHidden().toggleStyle(.switch)
            }.controlSize(.small)
            if awake.session == nil, let note = awake.last?.reason.note {
                Text(note).font(.caption).foregroundStyle(Ink.clay).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
