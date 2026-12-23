import SwiftUI
import UniformTypeIdentifiers

private struct MemoryReport: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data
    init(_ points: [MemoryPoint]) { data = MemoryHistory.csv(points) }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private enum MemorySeries: String, CaseIterable {
    case used = "사용 중", compressed = "압축됨", swap = "스왑"
    func value(_ point: MemoryPoint) -> Int64? {
        switch self {
        case .used: return point.used
        case .compressed: return point.compressed
        case .swap: return point.swap
        }
    }
}

struct MemoryTrend: View {
    @EnvironmentObject private var monitor: MemoryMonitor
    @HouseState private var seconds = 300
    @HouseState private var series = MemorySeries.used
    @HouseState private var hover: Double?
    @HouseState private var report: MemoryReport?
    @HouseState private var exporting = false
    @HouseState private var exportError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let now = monitor.reading?.date ?? Date()
                let points = monitor.history.points(seconds: Double(seconds), now: now)
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Picker("항목", selection: $series) {
                            ForEach(MemorySeries.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 245)
                        Spacer()
                        Picker("기간", selection: $seconds) {
                            Text("5분").tag(300)
                            Text("1시간").tag(3600)
                            Text("24시간").tag(86400)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 205)
                        ExportHistoryButton(disabled: points.isEmpty || exporting) {
                            exportError = nil
                            report = MemoryReport(points)
                            exporting = true
                        }
                    }
                    if let error = exportError { Text(error).font(.caption).foregroundStyle(Ink.clay) }
                    if seconds == 86400 {
                        Text("24시간 기록은 약 5분 간격으로 요약하며 압력 변화를 포함합니다.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if points.count > 1, let peak = points.compactMap(series.value).max() {
                        chart(points, now: now, peak: peak)
                    } else {
                        Text(points.count > 1 ? "선택한 기간의 기록 없음" : "두 번째 측정부터 그래프가 표시됩니다.")
                            .frame(maxWidth: .infinity).foregroundStyle(.secondary).padding(24)
                    }
                }.padding(16).panelStyle()
                if let sample = monitor.reading {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("메모리 세부 정보").font(.headline)
                        HStack(spacing: 22) {
                            VStack(spacing: 9) {
                                LabeledContent("비어 있는 RAM", value: memoryText(sample.free))
                                LabeledContent("할당된 스왑", value: memoryText(sample.swapTotal))
                            }
                            Divider()
                            VStack(spacing: 9) {
                                LabeledContent("스왑 읽기", value: "\(sample.swapIns.formatted())페이지")
                                LabeledContent("스왑 쓰기", value: "\(sample.swapOuts.formatted())페이지")
                            }
                        }.font(.callout.monospacedDigit())
                        Text("스왑 읽기와 쓰기는 시동 후 누적 페이지 수입니다.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panelStyle()
                }
            }
        }.fileExporter(isPresented: $exporting, document: report, contentType: .commaSeparatedText,
                       defaultFilename: "DachsHouse-Memory") { result in
            if case .failure(let error) = result { exportError = "저장 실패  " + error.localizedDescription }
            report = nil
        }
    }

    private func chart(_ points: [MemoryPoint], now: Date, peak: Int64) -> some View {
        let span = max(1, min(Double(seconds), now.timeIntervalSince(points[0].date)))
        let target = now.addingTimeInterval(-span * (1 - (hover ?? 1)))
        let selected = points.min { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) }!
        let maximum = max(peak, series == .used ? monitor.reading?.total ?? 0 : 0, 1 << 20)
        let minGap = seconds > 300 ? 650.0 : Double(monitor.interval) * 3
        return VStack(spacing: 8) {
            HStack {
                Text(clock(selected.date)).foregroundStyle(.secondary)
                Text(memoryText(series.value(selected))).font(.headline)
                Circle().fill(selected.pressure.color).frame(width: 8, height: 8)
                Text("압력 " + selected.pressure.label)
                Spacer()
                Text("최대 " + memoryText(peak))
            }.monospacedDigit()
            HStack(spacing: 10) {
                VStack(alignment: .trailing) {
                    Text(memoryText(maximum))
                    Spacer()
                    Text(memoryText(maximum / 2))
                    Spacer()
                    Text("0 B")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                plot(points, selected: selected, now: now, span: span, maximum: maximum, minGap: minGap)
            }.frame(height: 92)
            HStack {
                Text(clock(points[0].date))
                Spacer()
                ForEach([MemoryPressure.normal, .warning, .critical], id: \.self) { pressure in
                    Circle().fill(pressure.color).frame(width: 7, height: 7)
                    Text(pressure.label)
                }
                Spacer()
                Text(clock(now))
            }.font(.caption).foregroundStyle(.secondary)
            // A short pressure spike can be narrower than one pixel on the day chart.
            if let worst = points.max(by: { $0.pressure.rawValue < $1.pressure.rawValue }),
               worst.pressure == .warning || worst.pressure == .critical {
                HStack {
                    Circle().fill(worst.pressure.color).frame(width: 8, height: 8)
                    Text("최고 압력 \(worst.pressure.label)  ·  \(clock(worst.date))")
                    Spacer()
                }.font(.caption.monospacedDigit())
            }
        }
    }

    /// The day chart starts yesterday, so it needs the date and not the seconds.
    private func clock(_ date: Date) -> String {
        seconds > 3600 ? dayTime(date) : date.formatted(.dateTime.hour().minute().second())
    }

    private func plot(_ points: [MemoryPoint], selected: MemoryPoint, now: Date, span: Double, maximum: Int64, minGap: Double) -> some View {
        GeometryReader { geo in
            Canvas { context, size in
                let top = 6.0, height = size.height - 12
                for fraction in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    let y = top + fraction * height
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.secondary.opacity(0.25)), style: .init(dash: [3, 4]))
                }
                // One stroke and one fill per pressure colour. An hour at a two-second pace is 1,800 points, and the plot is drawn again
                // for every sample and every move of the pointer.
                let levels: [MemoryPressure] = [.unknown, .normal, .warning, .critical]
                var lines = [MemoryPressure: Path](), dots = [MemoryPressure: Path]()
                var marked: (CGRect, Color)?
                var previous: (CGPoint, Date, MemoryPressure)?
                for point in points {
                    guard let value = series.value(point) else { previous = nil; continue }
                    let x = 4 + (size.width - 8) * (1 - now.timeIntervalSince(point.date) / span)
                    let y = top + height * (1 - Double(value) / Double(maximum))
                    let position = CGPoint(x: x, y: y)
                    if let (from, date, level) = previous, point.date.timeIntervalSince(date) <= minGap {
                        lines[level, default: Path()].move(to: from)
                        lines[level, default: Path()].addLine(to: position)
                    }
                    if selected.date == point.date { marked = (CGRect(x: x - 4, y: y - 4, width: 8, height: 8), point.pressure.color) }
                    else { dots[point.pressure, default: Path()].addEllipse(in: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)) }
                    previous = (position, point.date, point.pressure)
                }
                for level in levels { if let path = lines[level] { context.stroke(path, with: .color(level.color), lineWidth: 2) } }
                for level in levels { if let path = dots[level] { context.fill(path, with: .color(level.color)) } }
                if let marked { context.fill(Path(ellipseIn: marked.0), with: .color(marked.1)) }
            }.onContinuousHover { phase in
                if case .active(let location) = phase { hover = location.x / max(1, geo.size.width) }
                else { hover = nil }
            }
        }.accessibilityHidden(true)
    }
}
