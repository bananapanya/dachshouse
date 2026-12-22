import SwiftUI
import AppKit

// Use the State property-wrapper type with both CLT and Xcode SDKs.
typealias HouseState<Value> = SwiftUI.State<Value>

enum AppearanceChoice: String, CaseIterable {
    case system, light, dark
    var label: String {
        switch self { case .system: return "시스템"; case .light: return "라이트"; case .dark: return "다크" }
    }
    var scheme: ColorScheme? {
        switch self { case .system: return nil; case .light: return .light; case .dark: return .dark }
    }
    var native: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
/// The colors of the chosen theme (`HouseTheme`). Each follows the theme and the light or dark mode by itself.
enum Ink {
    private static func ink(_ pair: KeyPath<Tone, Tone.Pair>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let pair = HouseTheme.current.tone[keyPath: pair]
            return NSColor(rgb: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? pair.dark : pair.light)
        })
    }
    static let side = ink(\.side)
    static let navText = ink(\.navText)
    static let navSelected = ink(\.navSelected)
    static let clay = ink(\.clay)
    static let paper = ink(\.paper)
    static let card = ink(\.card)
    static let active = ink(\.active)
    static let accent = ink(\.accent)
    /// Accent behind white text. The dark-theme accent is too light for white, so this one stays deeper.
    static let badge = ink(\.badge)
    static let heroText = ink(\.heroText)
    static let band = ink(\.band)
    static let colors = (0..<5).map { index in ink(\.series[index]) }
}
extension Color {
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}
extension Ink {
    // One color per measurement, shared by tiles, page summaries, popups and menu bar previews.
    static let cpu = accent
    static let memory = colors[0]
    static let disk = colors[2]
    static let battery = colors[1]
    static let download = colors[4]
    static let upload = colors[3]
}
extension View {
    func panelStyle() -> some View {
        background(RoundedRectangle(cornerRadius: 11).fill(Ink.card))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.09)))
    }
    /// Column titles for a list, as the header of a pinned section. Placed above the scroll view instead,
    /// they would not line up with the rows on a Mac that always shows scroll bars.
    func listHeader() -> some View {
        VStack(spacing: 0) {
            font(.caption).foregroundStyle(.secondary).frame(height: 30)
            Divider()
        }.background(Ink.card)
    }
    /// A padded card. Use this instead of choosing a padding per screen.
    func cardStyle() -> some View { padding(16).frame(maxWidth: .infinity, alignment: .leading).panelStyle() }
    /// The flat summary band at the top of a status screen.
    func heroStyle(height: CGFloat? = nil) -> some View {
        padding(.horizontal, 20).padding(.vertical, 16).frame(height: height)
            .foregroundStyle(Ink.heroText)
            .background(Ink.band, in: RoundedRectangle(cornerRadius: 11))
    }
}
/// Text link into System Settings or another app. A bare `Link` would use the system blue.
struct QuietLink: View {
    let title: String
    let destination: URL
    var body: some View {
        Link(destination: destination) { Label(title, systemImage: "arrow.up.right") }
            .font(.callout).foregroundStyle(Ink.accent)
    }
}
/// Heading above a list or group of cards.
struct SectionTitle: View {
    let title: String
    var count: Int? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let count { Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
        }
    }
}
/// When the value on screen was read. Page headers show it next to the refresh button.
struct MeasuredLabel: View {
    let date: Date
    var seconds = false
    var body: some View {
        Label(seconds ? date.formatted(.dateTime.hour().minute().second()) : date.formatted(.dateTime.hour().minute()),
              systemImage: "clock.arrow.circlepath")
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).help(dayTime(date) + " 측정")
    }
}
/// One fact in a summary band: the name on the left edge, its value on the right.
struct FactRow: View {
    let title: String
    let value: String
    var warning = false
    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 0)
            Text(value).fontWeight(.semibold).foregroundStyle(warning ? Ink.clay : Ink.heroText)
        }.font(.callout.monospacedDigit()).lineLimit(1).accessibilityElement(children: .combine)
    }
}
/// The large number of a summary, with its unit or qualifier beside it.
struct BigValue: View {
    let value: String
    var suffix: String? = nil
    var size: CGFloat = 26
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).font(.system(size: size, weight: .semibold)).monospacedDigit()
                .tracking(-size / 40).lineLimit(1).minimumScaleFactor(0.7)
            if let suffix { Text(suffix).font(size > 30 ? .callout : .caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
        }
    }
}
struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11).frame(minHeight: 30)
            .foregroundStyle(primary ? Ink.paper : Ink.accent)
            .background(primary ? Ink.accent : Ink.active, in: RoundedRectangle(cornerRadius: 7))
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.7 : 1)
    }
}
struct PageTitle: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
enum DachsAge: String, CaseIterable, Codable {
    case puppy, young, adult, senior
    var title: String {
        switch self {
        case .puppy: return "아기 닥스"
        case .young: return "청년 닥스"
        case .adult: return "성견 닥스"
        case .senior: return "노년 닥스"
        }
    }
}

private struct DachsAgeKey: EnvironmentKey {
    static let defaultValue = DachsAge.adult
}

extension EnvironmentValues {
    var dachsAge: DachsAge {
        get { self[DachsAgeKey.self] }
        set { self[DachsAgeKey.self] = newValue }
    }
}

enum Pose: String, CaseIterable, Codable { case sniff, stretch, listen, retrieve, peek, rest, run, sleep, dig }

enum DachsArt {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(_ pose: Pose, age: DachsAge) -> NSImage? {
        let key = "Dachs-" + (age == .adult ? "" : age.rawValue + "-") + pose.rawValue
        if let hit = Self.cache.object(forKey: key as NSString) { return hit }
        guard let image = Bundle.main.url(forResource: key, withExtension: "png").flatMap(NSImage.init(contentsOf:)) else {
            return age == .adult ? nil : Self.image(pose, age: .adult)
        }
        Self.cache.setObject(image, forKey: key as NSString)
        return image
    }
}

struct PoseArt: View {
    let pose: Pose
    let height: CGFloat
    var age: DachsAge? = nil
    @Environment(\.dachsAge) private var family
    var body: some View {
        if let image = DachsArt.image(pose, age: age ?? family) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(height: height).accessibilityHidden(true)
        }
    }
}
struct EmptyBlock: View {
    let icon: String
    let title: String
    var message = ""
    var pose: Pose?
    var body: some View {
        VStack(spacing: 9) {
            if let pose { PoseArt(pose: pose, height: 80).padding(.bottom, 4) }
            else { Image(systemName: icon).font(.system(size: 24)).foregroundStyle(Ink.accent) }
            Text(title).font(.headline)
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }.frame(maxWidth: .infinity).padding(26)
    }
}
func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
struct RevealButton: View {
    let url: URL
    var body: some View {
        Button { reveal(url) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain)
            .help("Finder에서 보기").accessibilityLabel(url.lastPathComponent + " Finder에서 보기")
    }
}
func showFolder(_ url: URL) {
    let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? url : url.deletingLastPathComponent()
    // Early releases of Dachsniff used the second ID.
    let sniffers = ["com.bananapanya.dachsniff", "local.dachsniff.Dachsniff"]
    if let app = sniffers.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
        NSWorkspace.shared.open([directory], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    } else { NSWorkspace.shared.open(directory) }
}
func dayTime(_ date: Date) -> String { date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "ko_KR"))) }
