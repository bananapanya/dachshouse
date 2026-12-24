import Foundation
import QuartzCore

@MainActor func checkWidgetData() throws {
    try checkWidgetBoard()
    try checkWidgetComparison()
    try checkWidgetBars()
    try checkPalettes()
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    func t(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    typealias Point = WidgetSeries.Sample
    let samples = [Point(t(0), 0.2), Point(t(4), 0.5), Point(t(30), 0.6),
                   Point(t(31), 0.4, restart: true), Point(t(36), 0.8)]
    let cpu = WidgetSeries(.cpu, samples: samples, gap: 10, window: 60)
    try expect(cpu.duration == 36 && cpu.samples[2].restart && cpu.samples[3].restart &&
               !cpu.samples[4].restart && cpu.nearest(0.5) == nil && cpu.nearest(30.5 / 36) == nil,
               "Leave sleep and explicit network breaks empty on the time axis")
    try expect(cpu.nearest(0.09)?.value == 0.5 && cpu.nearest(1)?.value == 0.8 &&
               cpu.change == "+60%p" && cpu.fraction(0.5) == 0.5,
               "Cursor snaps by date, percentages use the full scale and changes use percentage points")
    let ram = WidgetSeries(.memory, samples: [Point(t(1), 6e9), Point(t(10), 6e9)], gap: 50, window: 900)
    try expect(ram.fraction(6e9) == 0.5 && ram.change == "변화 없음", "Stable memory does not fill the entire chart")
    let single = WidgetSeries(.disk, samples: [Point(t(0), 6e9), Point(t(3600), 5e9)], gap: 900, window: 60)
    try expect(single.samples.count == 1 && single.change == nil && single.duration == 0,
               "Do not report a change without a second comparable reading")
    let duplex = WidgetSeries(.network, samples: [Point(t(0), 20, secondary: 80), Point(t(3), 0, secondary: 5)],
                              gap: 12, window: 120)
    try expect(duplex.upper == 80 && duplex.fraction(20) == 0.25 && duplex.samples.last?.value == 0,
               "Both transfer directions share a scale, including real zero rates")
    let minute = WidgetSeries(.cpu, samples: [Point(t(0), 0.1), Point(t(118), 0.2)], gap: 120, window: 120)
    try expect(minute.span == "최근 1분 58초", "Keep the actual span for charts shorter than two minutes")
    let evening = Calendar.current.date(bySettingHour: 19, minute: 7, second: 2, of: start)!
    try expect(WidgetFace.widgetTime(evening) == "19:07" && WidgetFace.widgetTime(evening, seconds: true) == "19:07:02",
               "Activity, history and clock use the same unambiguous 24-hour time")

    var week = CareWeek()
    let dates = CareWeek.dates(at: start)
    _ = week.observe(date: dates[6], pressure: .warning, thermal: .fair)
    _ = week.observe(date: dates[2], thermal: .serious)
    _ = week.observe(date: dates[0], pressure: .normal)
    let columns = week.columns(at: start)
    try expect(columns.map(\.date) == Array(dates.reversed()) && columns[0].pressure == .warning &&
               columns[1].pressure == nil && columns[1].thermal == nil && columns[4].pressure == nil &&
               columns[4].thermal == ProcessInfo.ThermalState.serious.rawValue && columns[6].pressure == .normal,
               "Weekly widgets display seven calendar days without inventing normal values in gaps")
    for compact in [false, true] {
        var options = WidgetOptions(enabled: true, compact: compact, content: .network, layout: .vitals)
        try expect(!options.needsNetwork && options.displayName == "진단" &&
                   options.destination(at: .init(x: 80, y: 134)) == .diagnosis &&
                   options.destination(at: .init(x: 80, y: 135)) == .activity,
                   "Both diagnostic widget sizes route the activity footer separately")
        options.design = .week
        try expect(!options.needsNetwork && options.displayName == "주간" &&
                   options.destination(at: .init(x: 80, y: 160)) == .care,
                   "Weekly widgets ignore a previously selected network channel")
        options.design = .history
        try expect(options.needsNetwork && options.destination(at: .zero) == .network,
                   "Returning to a chart restores the selected channel")
        options.design = .dials
        let points: [CGPoint] = compact ? [.init(x: 40, y: 40), .init(x: 120, y: 40), .init(x: 40, y: 130), .init(x: 120, y: 130)]
                                         : [44, 132, 220, 308].map { .init(x: $0, y: 80) }
        try expect(!options.needsNetwork && points.map { options.destination(at: $0) } == [.mac, .memory, .overview, .battery] &&
                   options.destination(at: points[3], hasBattery: false) == .overview &&
                   options.dialMetrics(hasBattery: false) == [.cpu, .memory, .disk],
                   "Simple rings omit missing batteries and follow the rendered grid")
        options.design = .compare
        try expect(!options.needsNetwork && options.destination(at: .zero) == .mac,
                   "Only CPU and memory are compared even after viewing a network chart")
        options.design = .columns
        try expect(options.needsNetwork && options.destination(at: .zero) == .network, "Network bar chart")
        options.design = .companion
        try expect(options.needsNetwork && options.destination(at: .zero) == .network, "Network pet chart")
    }

    let disk = VolumePoint(date: t(70), total: 1000, free: 300)
    let low = BatteryReading(source: ["Type": "InternalBattery", "Max Capacity": 100,
                                     "Current Capacity": 8, "Power Source State": "Battery Power"])
    let urgent = WidgetData(cpu: nil, cpuHistory: [], memory: nil, memoryHistory: [],
                            disk: .init(date: start, total: 1000, free: 49), diskHistory: [],
                            battery: low, hasBattery: true, chargeHistory: [], network: TransferHistory(), mood: .low)
    try expect(urgent.warning(.disk) && urgent.warning(.battery) && !urgent.warning(.memory) &&
               !DachsMood.lowSpace(.init(date: start, total: 1000, free: 50)) &&
               !DachsMood.lowSpace(.init(date: start, total: 1000, free: -1)),
               "A low battery must not mask a concurrent disk warning, and invalid storage is not low space")
    let battery = BatteryReading(source: ["Type": "InternalBattery", "Max Capacity": 100,
                                          "Current Capacity": 70, "Power Source State": "Battery Power"], date: t(700))
    let data = WidgetData(cpu: nil, cpuHistory: [], memory: nil, memoryHistory: [], disk: disk,
                          diskHistory: [VolumePoint(date: t(3), total: 500, free: 100),
                                        VolumePoint(date: t(5), total: 1000, free: 400), disk],
                          battery: battery, hasBattery: true,
                          chargeHistory: [BatteryPoint(date: start, level: 65, connected: true)],
                          network: TransferHistory(), mood: .waiting)
    try expect(data.series(.disk).samples.map(\.value) == [400, 300] && data.fraction(.disk) == 0.3,
               "Free space uses the current volume size and does not duplicate the latest reading")
    try expect(data.series(.battery).samples.map(\.plugged) == [true, false] &&
               data.series(.battery).change == "+5%p", "Include fresh power readings and preserve charging intervals")
    let resumed = WidgetData(cpu: nil, cpuHistory: [], memory: nil, memoryHistory: [], disk: nil, diskHistory: [],
                             battery: battery, hasBattery: true,
                             chargeHistory: [.init(date: t(600), level: 71, connected: false),
                                             .init(date: t(700), level: 70, connected: false, startsSegment: true)],
                             network: TransferHistory(), mood: .waiting)
    try expect(resumed.series(.battery).samples.count == 2 && resumed.series(.battery).nearest(0.5) == nil,
               "Keep the segment break when the live battery level is already in the history")
    try expect(data.value(.network) == "—" && data.upstream == "—" && data.value(.cpu) == "—" &&
               data.value(.memory) == "—" && data.series(.network).samples.isEmpty, "Missing samples never become zero")

    let id = "DachsHouse.WidgetChecks"
    let prefs = UserDefaults(suiteName: id)!
    prefs.removePersistentDomain(forName: id) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: id) }
    let model = HouseModel(preferences: prefs)
    try expect(model.widget.design == .instruments && !model.widget.enabled, "The new dashboard starts hidden")
    try expect(model.widget.decoration == .still && WidgetSkin.liquid.glass && WidgetSkin.liquid.paint.dark &&
               WidgetSkin.frost.glass && !WidgetSkin.frost.paint.dark && !WidgetSkin.mint.paint.dark,
               "Effects are opt-in and glass tints use the correct foreground contrast")
    for skin in WidgetSkin.allCases {
        for effect in WidgetEffect.allCases {
            var options = WidgetOptions(content: .memory, skin: skin, layout: .companion, pet: .corgi)
            options.decoration = effect
            let roundTrip = try JSONDecoder().decode(WidgetOptions.self, from: JSONEncoder().encode(options))
            try expect(roundTrip == options && roundTrip.decoration == effect,
                       "Retain the animal, chart, skin and effect for each panel")
        }
    }
    for effect in WidgetEffect.allCases {
        let stage = DecorationStage(frame: NSRect(x: 0, y: 0, width: 352, height: 176))
        stage.show(effect, WidgetSkin.porcelain.paint, moving: false)
        try expect(stage.shapes.isEmpty == (effect == .still) && stage.shapes.allSatisfy { $0.layer.contents != nil && $0.layer.animationKeys() == nil },
                   "A paused effect is a still picture")
        stage.show(effect, WidgetSkin.porcelain.paint, moving: true)
        for (layer, loops) in stage.shapes {
            try expect(!loops.isEmpty && layer.animationKeys()?.count == loops.count, "Every shape plays its own loops")
            for loop in loops.compactMap({ $0 as? CAPropertyAnimation }) {
                try expect(loop.repeatCount == .infinity && loop.preferredFrameRateRange.maximum <= 15, "Effects drift at a low frame rate")
                // Where the loop starts is where the shape rests, so playing does not make it jump.
                guard let key = loop.keyPath, let rest = (layer.value(forKeyPath: key) as? NSNumber)?.doubleValue else { throw TestFailure(message: "Animated value") }
                let turn = loop.timeOffset / loop.duration
                let start: Double, reach: Double
                if let keys = loop as? CAKeyframeAnimation, let values = keys.values as? [Double] {
                    let place = turn * Double(values.count - 1)
                    let index = min(Int(place), values.count - 2)
                    let part = place - Double(index)
                    start = values[index] * (1 - part) + values[index + 1] * part
                    reach = values.max()! - values.min()!
                } else if let swing = loop as? CABasicAnimation, let from = swing.fromValue as? Double, let to = swing.toValue as? Double {
                    reach = to - from
                    start = from + reach * (1 - cos(turn * Double.pi)) / 2
                } else { throw TestFailure(message: "Unknown loop") }
                try expect(abs(start - rest) <= reach * 0.02, "\(effect) \(key) starts at \(start), rests at \(rest)")
            }
        }
        stage.show(effect, WidgetSkin.porcelain.paint, moving: false)
        try expect(stage.shapes.allSatisfy { $0.layer.animationKeys() == nil }, "Covering the widget stops its effect")
    }
    let future = try JSONDecoder().decode(WidgetOptions.self, from: Data(#"{"skin":"liquid","effect":"future","layout":"dials"}"#.utf8))
    try expect(future.decoration == .still && future.skin == .liquid && future.design == .dials,
               "An unknown effect cannot discard the chosen style")
    model.widget = WidgetOptions(enabled: true, floating: true, compact: true, fixedPose: .stretch, age: .young, hideMascot: true)
    for preset in WidgetPreset.all {
        model.widget.apply(preset)
        let saved = HouseModel(preferences: prefs).widget
        try expect(saved.design == preset.layout && saved.content == preset.content && saved.skin == preset.skin &&
                   saved.enabled && saved.floating && saved.compact && saved.fixedPose == .stretch &&
                   saved.age == .young && saved.hideMascot == true, "Presets only change layout, content and finish")
    }
    let network = NetworkMonitor(preferences: prefs)
    network.display(.widgetPreview, visible: true)
    try expect(network.cadence == 5, "An open network preview samples aggregate counters")
    network.display(.widget, visible: true)
    network.display(.widgetPreview, visible: false)
    try expect(network.cadence == 5, "Closing the preview leaves the visible panel active")
    network.display(.widget, visible: false)
    try expect(network.cadence == nil, "Hiding the last network surface stops sampling")
}
