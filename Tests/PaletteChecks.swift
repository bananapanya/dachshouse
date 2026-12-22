import AppKit

private func luminance(_ rgb: Int) -> Double {
    func part(_ shift: Int) -> Double {
        let c = Double((rgb >> shift) & 255) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
}

private func contrast(_ a: Int, _ b: Int) -> Double {
    let high = max(luminance(a), luminance(b)), low = min(luminance(a), luminance(b))
    return (high + 0.05) / (low + 0.05)
}

/// Every theme keeps text, buttons, warnings and chart colors readable in both modes.
@MainActor func checkPalettes() throws {
    for theme in HouseTheme.allCases {
        let tone = theme.tone
        for dark in [false, true] {
            func value(_ pair: Tone.Pair) -> Int { dark ? pair.dark : pair.light }
            let name = theme.rawValue + (dark ? " dark" : " light")
            let text = dark ? 0xFFFFFF : 0x000000
            let surfaces = [tone.paper, tone.card, tone.band].map(value)
            try expect(surfaces.allSatisfy { contrast(text, $0) >= 11 }, name + ": body text on each surface")
            try expect((surfaces + [value(tone.active)]).allSatisfy { contrast(value(tone.accent), $0) >= 4.5 },
                       name + ": accent text on each surface and on a button")
            try expect(contrast(value(tone.paper), value(tone.accent)) >= 4.5, name + ": label of a primary button")
            try expect(contrast(value(tone.navText), value(tone.side)) >= 7 &&
                       contrast(value(tone.navText), value(tone.navSelected)) >= 7, name + ": sidebar rows")
            try expect(contrast(value(tone.heroText), value(tone.band)) >= 7, name + ": summary band")
            try expect(contrast(0xFFFFFF, value(tone.badge)) >= 4.5, name + ": white text on a badge")
            try expect(surfaces.allSatisfy { contrast(value(tone.clay), $0) >= 4 }, name + ": warnings")
            try expect(tone.series.count == 5 && tone.series.allSatisfy { contrast(value($0), value(tone.card)) >= 2.4 },
                       name + ": chart colors on a card")
        }
    }

    try expect(WidgetSkin.scenes + WidgetSkin.tones == WidgetSkin.allCases && WidgetSkin.tones.first == .house &&
               WidgetSkin.tones.count == 1 + 2 * (HouseTheme.allCases.count - 1), "One skin follows the app, two belong to each new theme")
    for skin in WidgetSkin.tones.dropFirst() {
        let rgb = skin.paint.rgb
        try expect(skin.paint.pattern.themed && !skin.glass, "\(skin): theme skins draw their own background")
        for background in rgb.prefix(2) {
            try expect(contrast(rgb[2], background) >= 9, "\(skin): text across the gradient")
            try expect(rgb.suffix(3).allSatisfy { contrast($0, background) >= 3.6 }, "\(skin): chart colors across the gradient")
        }
    }
    for skin in WidgetSkin.allCases {
        let rgb = skin.paint.rgb
        try expect(contrast(rgb[2], rgb[0]) >= 7 && contrast(rgb[2], rgb[1]) >= 7, "\(skin): text stays readable")
    }

    let domain = "DachsHouse.PaletteChecks"
    let prefs = UserDefaults(suiteName: domain)!
    prefs.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer {
        prefs.removePersistentDomain(forName: domain)
        HouseTheme.apply(.walnut)
    }
    let model = HouseModel(preferences: prefs)
    try expect(model.theme == .walnut && HouseTheme.current == .walnut, "The first theme is the one the app always had")
    try expect(WidgetSkin.house.resolved(night: false) == .cream && WidgetSkin.house.resolved(night: true) == .walnut &&
               WidgetSkin.grove.resolved(night: true) == .grove, "Only the app-theme skin changes with the theme")
    var seen = Set<WidgetSkin>()
    for theme in HouseTheme.allCases {
        model.theme = theme
        try expect(HouseTheme.current == theme && HouseModel(preferences: prefs).theme == theme, "\(theme): applied at once and restored on launch")
        let day = WidgetSkin.house.resolved(night: false), night = WidgetSkin.house.resolved(night: true)
        try expect(!day.paint.dark && night.paint.dark && day != .house && night != .house &&
                   seen.insert(day).inserted && seen.insert(night).inserted, "\(theme): a light and a dark widget skin of its own")
    }
    prefs.set("future", forKey: "houseTheme")
    try expect(HouseModel(preferences: prefs).theme == .walnut && HouseTheme.current == .walnut, "An unknown saved theme falls back to the first")

    let saved = try JSONDecoder().decode(WidgetOptions.self, from: Data(#"{"skin":"house","layout":"mix"}"#.utf8))
    try expect(saved.skin == .house && saved.design == .mix, "A widget remembers that it follows the app")
    try expect(Set(WidgetPreset.all.map(\.id)).count == WidgetPreset.all.count && WidgetPreset.all.count % 6 == 0,
               "Presets have distinct names and fill their rows")
}
