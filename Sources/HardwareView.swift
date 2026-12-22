import SwiftUI

/// Under the CPU band: what the total hides. One full core, a busy graphics processor or a drive at work.
/// A single line, so the list of apps below keeps its rows.
struct HardwareStrip: View {
    let reading: HardwareReading?
    var groups = CoreLayout.current

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 14) {
                Text("코어").font(.headline)
                // Narrower bars keep a Mac with dozens of cores, or a narrow window, on one line.
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(slim...3), id: \.self) { level in
                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(groups, id: \.cores) { CoreBars(group: $0, reading: reading, slim: level) }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            HStack(spacing: 10) {
                Text("GPU").font(.headline)
                Text(cpuPercent(reading?.gpu)).font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 44, alignment: .trailing)
                Meter(fraction: reading?.gpu, color: Ink.cpu).frame(minWidth: 36, maxWidth: 110)
            }
            .help("그래픽 프로세서가 일한 시간의 비율 · 여러 개면 가장 높은 값")
            .accessibilityElement(children: .ignore).accessibilityLabel("GPU 사용률 " + cpuPercent(reading?.gpu))
            Divider()
            HStack(spacing: 12) {
                Text("디스크").font(.headline)
                VStack(spacing: 1) {
                    rate("읽기", reading?.disk?.read)
                    rate("쓰기", reading?.disk?.written)
                }.frame(width: 116)
            }.help("연결된 디스크를 모두 더한 읽기·쓰기 속도 · 디스크 이미지 제외")
        }
        .lineLimit(1).frame(height: Self.height)
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity).panelStyle()
    }

    static let height: CGFloat = 32
    private var slim: Int {
        let count = groups.reduce(0) { $0 + $1.cores.count }
        return count <= 12 ? 0 : count <= 24 ? 1 : count <= 40 ? 2 : 3
    }

    private func rate(_ title: String, _ speed: Double?) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(TransferRate.text(speed)).fontWeight(.medium).monospacedDigit()
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
}

private struct CoreBars: View {
    let group: CoreGroup
    let reading: HardwareReading?
    let slim: Int

    private func busy(_ core: Int) -> Double? {
        reading?.cores.flatMap { $0.indices.contains(core) ? $0[core] : nil }
    }

    var body: some View {
        let average = cpuPercent(reading?.average(group))
        HStack(alignment: .bottom, spacing: 8) {
            if !group.name.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.name).font(.caption).foregroundStyle(.secondary)
                    Text(average).font(.callout.weight(.semibold).monospacedDigit())
                }.fixedSize()
            }
            HStack(alignment: .bottom, spacing: [3, 2, 2, 1][slim]) {
                ForEach(group.cores, id: \.self) { core in
                    let value = busy(core)
                    RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.09))
                        .overlay(alignment: .bottom) {
                            if let value {
                                Rectangle().fill(Ink.cpu).frame(height: HardwareStrip.height * max(0, min(value, 1)))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                        .frame(width: [9, 6, 4, 2][slim], height: HardwareStrip.height)
                        .help("코어 \(core + 1) · " + cpuPercent(value))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((group.name.isEmpty ? "" : group.name + " ") + "코어 \(group.cores.count)개 평균 " + average)
    }
}
