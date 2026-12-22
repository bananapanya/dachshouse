import AppKit
import SwiftUI

extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension Color {
    init(rgb: Int) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
    init(_ pair: Tone.Pair) { self.init(light: NSColor(rgb: pair.light), dark: NSColor(rgb: pair.dark)) }
}

/// The colors of one theme. Each is a light and a dark value.
/// The new sets share one lightness per role with the first, so text contrast holds in all of them (`Tests/ThemeChecks.swift`).
struct Tone {
    typealias Pair = (light: Int, dark: Int)
    let side, navText, navSelected, paper, card, active, band, heroText, accent, badge, clay: Pair
    /// Memory, battery, storage, upload and download, in that order. The second stays warm: it also marks a warning.
    let series: [Pair]

    static let walnut = Tone(
        side: (0xECDEC9, 0x31241E), navText: (0x412C1F, 0xFFFFFF), navSelected: (0xFDF6E6, 0x4C403B),
        paper: (0xF8F4EB, 0x24201D), card: (0xFFFFFF, 0x302925), active: (0xEEE1CE, 0x4F3E30),
        band: (0xF0E5D3, 0x3E3129), heroText: (0x442D1D, 0xF6E9D5), accent: (0x693E25, 0xEBBF8A),
        badge: (0x693E25, 0x9E6638), clay: (0xA84D2E, 0xF5AB78),
        series: [(0x2B7059, 0x2B7059), (0xCF8247, 0xCF8247), (0x698CAD, 0x698CAD), (0xB0A363, 0xB0A363), (0x9C7899, 0x9C7899)])
    static let mono = Tone(
        side: (0xDEE0E4, 0x26272A), navText: (0x2E3035, 0xFFFFFF), navSelected: (0xF6F7F9, 0x424346),
        paper: (0xF4F4F6, 0x202022), card: (0xFFFFFF, 0x2A2B2D), active: (0xE1E3E7, 0x404246),
        band: (0xE5E7EB, 0x333437), heroText: (0x303339, 0xE9EBEF), accent: (0x2D3037, 0xDBDEE5),
        badge: (0x2D3037, 0x55585F), clay: (0xA74E29, 0xFAA685),
        series: [(0x51846E, 0x84B8A1), (0x946E50, 0xCAA282), (0x567C9C, 0x89B0D2), (0x80794B, 0xB4AC7D), (0x896B8F, 0xBE9EC5)])
    static let ocean = Tone(
        side: (0xD0E3F3, 0x1E2933), navText: (0x1E3243, 0xFFFFFF), navSelected: (0xF1F8FF, 0x3B454E),
        paper: (0xEFF5FC, 0x1C2126), card: (0xFFFFFF, 0x242C32), active: (0xD3E6F6, 0x324454),
        band: (0xD9EAF8, 0x293641), heroText: (0x21344C, 0xDFEDFE), accent: (0x094E97, 0x9CC7FF),
        badge: (0x094E97, 0x4373B0), clay: (0xA74E29, 0xFAA685),
        series: [(0x388963, 0x6FBE95), (0xA36737, 0xDA9B6A), (0x05888E, 0x4FBEC4), (0x8A7627, 0xBEAA5E), (0x8568A7, 0xB99BDE)])
    static let nordic = Tone(
        side: (0xD2E3ED, 0x1F292F), navText: (0x21333D, 0xFFFFFF), navSelected: (0xF2F8FC, 0x3C454A),
        paper: (0xEFF5F9, 0x1C2124), card: (0xFFFFFF, 0x252C30), active: (0xD5E6F0, 0x34444E),
        band: (0xDBEAF3, 0x2B363D), heroText: (0x1B3741, 0xDDEFF5), accent: (0x125B70, 0x98D2E6),
        badge: (0x125B70, 0x397B91), clay: (0xA74E29, 0xFAA685),
        series: [(0x488857, 0x7CBD89), (0xA26835, 0xD99C68), (0x5A76B3, 0x8CAAEB), (0x8A7627, 0xBEAA5E), (0x91639C, 0xC796D2)])
    static let mint = Tone(
        side: (0xCEE6E0, 0x1C2B28), navText: (0x1A3631, 0xFFFFFF), navSelected: (0xF0FAF7, 0x3A4744),
        paper: (0xEEF7F5, 0x1B2221), card: (0xFFFFFF, 0x232D2B), active: (0xD1E9E3, 0x2E4842),
        band: (0xD7EDE8, 0x273834), heroText: (0x133A35, 0xDAF1ED), accent: (0x005D54, 0x7EDFD0),
        badge: (0x005D54, 0x048477), clay: (0xA74E29, 0xFAA685),
        series: [(0x3F7DAE, 0x73B1E6), (0xA26835, 0xD99C68), (0x776CAE, 0xAAA0E6), (0x807A2B, 0xB4AF61), (0xA15E85, 0xD891B9)])
    static let forest = Tone(
        side: (0xD7E5D4, 0x222A20), navText: (0x273523, 0xFFFFFF), navSelected: (0xF3F9F2, 0x3F463D),
        paper: (0xF1F6F0, 0x1E221D), card: (0xFFFFFF, 0x272D26), active: (0xDAE8D7, 0x394636),
        band: (0xDFEBDD, 0x2E372C), heroText: (0x213926, 0xE0F0E2), accent: (0x1D5B30, 0x98DEA6),
        badge: (0x1D5B30, 0x32854A), clay: (0xA74E29, 0xFAA685),
        series: [(0x04869C, 0x54BBD2), (0xA36737, 0xDA9B6A), (0x5477B2, 0x86ACEA), (0x807A2B, 0xB4AF61), (0x986193, 0xCF94C9)])
    static let sunset = Tone(
        side: (0xEFDCCC, 0x30251B), navText: (0x3F2C1B, 0xFFFFFF), navSelected: (0xFDF6EF, 0x4B4139),
        paper: (0xFAF3ED, 0x251F1B), card: (0xFFFFFF, 0x312923), active: (0xF2DFCF, 0x503E2E),
        band: (0xF5E4D6, 0x3E3126), heroText: (0x482A1D, 0xFCE6DC), accent: (0x913E10, 0xFEAE8B),
        badge: (0x913E10, 0xAA572F), clay: (0xA94849, 0xFDA19E),
        series: [(0x308A69, 0x68BF9B), (0x907326, 0xC5A75D), (0x377FAC, 0x6DB3E4), (0x6A823C, 0x9CB66F), (0x8966A3, 0xBE99DA)])
    static let rose = Tone(
        side: (0xF1D9DC, 0x312325), navText: (0x40292D, 0xFFFFFF), navSelected: (0xFEF4F6, 0x4C4041),
        paper: (0xFBF2F3, 0x251E1F), card: (0xFFFFFF, 0x322829), active: (0xF4DCDF, 0x513B3E),
        band: (0xF6E1E4, 0x3F2F32), heroText: (0x462930, 0xFBE5E9), accent: (0x8F2C4B, 0xF4ADBD),
        badge: (0x8F2C4B, 0xA1586A), clay: (0xA05602, 0xF3AC75),
        series: [(0x308A69, 0x68BF9B), (0x9C6D2C, 0xD2A061), (0x3F7DAE, 0x73B1E6), (0x7B7C2F, 0xAEB164), (0x7C6BAC, 0xAF9EE4)])
    static let iris = Tone(
        side: (0xDFDDF2, 0x272632), navText: (0x302D42, 0xFFFFFF), navSelected: (0xF7F6FF, 0x43424D),
        paper: (0xF4F3FB, 0x202026), card: (0xFFFFFF, 0x2B2A32), active: (0xE2E0F5, 0x413F53),
        band: (0xE6E5F7, 0x343240), heroText: (0x322F4A, 0xEAE9FD), accent: (0x523E9F, 0xC1BBFF),
        badge: (0x523E9F, 0x6F66AD), clay: (0xA74E29, 0xFAA685),
        series: [(0x308A69, 0x68BF9B), (0xA36737, 0xDA9B6A), (0x2F80AA, 0x67B5E1), (0x857829, 0xB9AC5F), (0xA15E85, 0xD891B9)])
}

enum HouseTheme: String, CaseIterable {
    case walnut, mono, ocean, nordic, mint, forest, sunset, rose, iris

    /// Every `Ink` color reads this each time SwiftUI resolves it.
    private(set) static var current = HouseTheme.walnut

    var title: String {
        switch self {
        case .walnut: return "닥스 브라운"
        case .mono: return "모노"
        case .ocean: return "오션"
        case .nordic: return "노르딕"
        case .mint: return "민트"
        case .forest: return "포레스트"
        case .sunset: return "선셋"
        case .rose: return "로즈"
        case .iris: return "아이리스"
        }
    }

    var tone: Tone {
        switch self {
        case .walnut: return .walnut
        case .mono: return .mono
        case .ocean: return .ocean
        case .nordic: return .nordic
        case .mint: return .mint
        case .forest: return .forest
        case .sunset: return .sunset
        case .rose: return .rose
        case .iris: return .iris
        }
    }

    /// SwiftUI keeps the colors it resolved until the color scheme changes, so a new theme would reach only the
    /// views that happen to update. Each window takes the other scheme for one layout pass and returns before
    /// anything is drawn: every color is resolved again, views keep their state and open sheets change with the rest.
    /// A window that asks for light or dark ignores its own appearance, so `turn` reverses that request meanwhile.
    @MainActor static func apply(_ theme: HouseTheme, turn: (Bool) -> Void = { _ in }) {
        guard theme != current else { return }
        current = theme
        guard NSApp != nil else { return }
        // The menu bar items draw no theme color, and `MenuRunner` compares their appearance with what macOS drew.
        let windows = NSApp.windows.filter { $0.contentView != nil && !$0.className.contains("StatusBar") }
        let chosen = windows.map(\.appearance)
        let dark = windows.map { $0.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        turn(true)
        for (window, dark) in zip(windows, dark) {
            window.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        turn(false)
        for (window, appearance) in zip(windows, chosen) {
            window.appearance = appearance
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }
}
