import SwiftUI

// Each finish owns its contrast and chart colors, independent of the host Mac's appearance.
private extension Color {
    init(rgb: Int) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct WidgetPaint {
    let base, end, ink, primary, secondary, tertiary: Color
    let font: Font.Design
    let radius: CGFloat
    let dark: Bool
    let pattern: Pattern
    enum Pattern { case plain, dots, grid, scan, glow, glass, gingham, fizz, dream, neon }

    init(_ base: Int, _ end: Int, _ ink: Int, _ first: Int, _ second: Int, _ third: Int,
         _ font: Font.Design, _ radius: CGFloat, _ pattern: Pattern = .plain) {
        self.base = Color(rgb: base)
        self.end = Color(rgb: end)
        self.ink = Color(rgb: ink)
        primary = Color(rgb: first)
        secondary = Color(rgb: second)
        tertiary = Color(rgb: third)
        self.font = font
        self.radius = radius
        self.pattern = pattern
        let brightness = 299 * (base >> 16) + 587 * ((base >> 8) & 255) + 114 * (base & 255)
        dark = brightness < 128_000
    }

    var muted: Color { ink.opacity(dark ? 0.78 : 0.76) }
    var recess: Color { ink.opacity(dark ? 0.14 : 0.10) }
    var card: Color { dark ? .white.opacity(0.085) : .white.opacity(0.74) }
    var alert: Color { Color(rgb: dark ? 0xFFAF87 : 0xAA3121) }
    var corner: CGFloat { radius * 0.56 }

    func number(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: font)
    }
}

extension WidgetSkin {
    var paint: WidgetPaint {
        switch self {
        case .liquid: return WidgetPaint(0x080A1C, 0x101C38, 0xEDF0FF, 0xDCE3FF, 0x8BC9FF, 0xD6B7FF, .default, 29, .glass)
        case .frost: return WidgetPaint(0xF6F9FF, 0xD1E4F5, 0x132B45, 0x203E69, 0x006C84, 0x6842A1, .default, 29, .glass)
        case .berry: return WidgetPaint(0xFFF2F0, 0xFFD3DF, 0x571F3C, 0xAF2356, 0x6C47A1, 0xC4355F, .rounded, 27, .gingham)
        case .mint: return WidgetPaint(0xE9FFF4, 0xAEE6DC, 0x163C45, 0x07685D, 0x5450AA, 0xBA344D, .rounded, 27, .fizz)
        case .lavender: return WidgetPaint(0xF4EEFF, 0xD5C8FF, 0x372859, 0x6443A8, 0x973059, 0x2D558E, .rounded, 27, .dream)
        case .neon: return WidgetPaint(0x111227, 0x06091C, 0xF4F3FF, 0x56F0FC, 0xFF89CA, 0xBBFF87, .monospaced, 19, .neon)
        case .porcelain: return WidgetPaint(0xF8FBFF, 0xDEE8F4, 0x172943, 0x165BDC, 0x007970, 0x7951C5, .rounded, 23, .dots)
        case .terminal: return WidgetPaint(0x081B19, 0x09110F, 0xD3FFDA, 0x65FA9F, 0xF6DA74, 0x83E3E7, .monospaced, 12, .scan)
        case .blueprint: return WidgetPaint(0x114588, 0x0B2A5A, 0xF2FBFF, 0x70EFF9, 0xFFCF73, 0xB5B4FF, .monospaced, 16, .grid)
        case .aurora: return WidgetPaint(0x202041, 0x110F27, 0xFAF7FF, 0x6FF3D2, 0xF9A5DE, 0xA5B7FF, .rounded, 24, .glow)
        case .grove: return WidgetPaint(0xF4FBDF, 0xD0E8BC, 0x133E27, 0x116E47, 0xAD491E, 0x41669B, .rounded, 23)
        case .coast: return WidgetPaint(0xFFEBD1, 0xF6B293, 0x512118, 0xAC361E, 0x005F6D, 0x833D71, .serif, 21)
        case .moon: return WidgetPaint(0x101C3A, 0x0A1125, 0xF6F7FF, 0x75D7FF, 0xFFDB85, 0xB1ABFF, .rounded, 23)
        case .snow: return WidgetPaint(0x37254E, 0x182648, 0xFAF6FF, 0xADF2FF, 0xFFC7B1, 0xD0BDFF, .rounded, 23)
        case .bloom: return WidgetPaint(0xFFF2F1, 0xF7CAD5, 0x57172C, 0xB31D50, 0x5344AF, 0x086E6B, .rounded, 24)
        case .cream: return WidgetPaint(0xFFFAEC, 0xF3DEB5, 0x462A17, 0x91401A, 0x0B706C, 0x795194, .serif, 20, .dots)
        case .walnut: return WidgetPaint(0x432A20, 0x241B18, 0xFFF5DC, 0xFFBC74, 0x99DCC8, 0xF4A3A2, .serif, 18)
        case .graphite: return WidgetPaint(0x26292C, 0x121416, 0xF6F6F3, 0xFF963B, 0xA7D4F7, 0xD3D4D5, .monospaced, 16, .dots)
        }
    }

    private static let art: [WidgetSkin: NSImage] = {
        var images = [WidgetSkin: NSImage]()
        for skin in WidgetSkin.allCases {
            if let url = Bundle.main.url(forResource: "Skin-" + skin.rawValue, withExtension: "jpg") {
                images[skin] = NSImage(contentsOf: url)
            }
        }
        return images
    }()

    func backdrop(scenic: Bool, translucent: Bool = false) -> some View {
        let p = paint
        return ZStack {
            LinearGradient(colors: [p.base, p.end], startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(translucent && glass ? 0.68 : 1)
            if glass {
                RadialGradient(colors: [.white.opacity(p.dark ? 0.10 : 0.50), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 190)
                LinearGradient(stops: [.init(color: .clear, location: 0.12),
                                       .init(color: p.tertiary.opacity(0.10), location: 0.32),
                                       .init(color: .clear, location: 0.36)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else if let art = Self.art[self] {
                GeometryReader { proxy in
                    Image(nsImage: art).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing).clipped()
                        .opacity(scenic ? 1 : 0.23)
                }
                if scenic {
                    LinearGradient(colors: [p.base.opacity(0.87), p.base.opacity(0.32), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            } else if p.pattern == .gingham || p.pattern == .fizz || p.pattern == .dream {
                WidgetPrint(p: p)
            } else if p.pattern == .glow || p.pattern == .neon {
                RadialGradient(colors: [p.tertiary.opacity(0.36), .clear], center: .topTrailing, startRadius: 0, endRadius: 183)
                RadialGradient(colors: [p.secondary.opacity(0.23), .clear], center: .bottomLeading, startRadius: 0, endRadius: 159)
            } else if p.pattern != .plain {
                Canvas { context, size in
                    var lines = Path()
                    let step: CGFloat = p.pattern == .scan ? 4 : 14
                    for y in stride(from: step / 2, to: size.height, by: step) {
                        lines.move(to: CGPoint(x: 0, y: y))
                        lines.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    if p.pattern == .grid {
                        for x in stride(from: step / 2, to: size.width, by: step) {
                            lines.move(to: CGPoint(x: x, y: 0))
                            lines.addLine(to: CGPoint(x: x, y: size.height))
                        }
                    }
                    let dots = p.pattern == .dots
                    context.stroke(lines, with: .color(p.ink.opacity(dots ? 0.105 : (p.pattern == .scan ? 0.04 : 0.09))),
                                   style: StrokeStyle(lineWidth: dots ? 1.1 : 0.65, lineCap: .round, dash: dots ? [0.2, 13.8] : []))
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct WidgetPrint: View {
    let p: WidgetPaint
    var body: some View {
        Canvas { context, size in
            if p.pattern == .gingham {
                for x in stride(from: 0.0, to: size.width, by: 22) {
                    context.fill(Path(CGRect(x: x, y: 0, width: 10, height: size.height)), with: .color(.white.opacity(0.26)))
                }
                for y in stride(from: 0.0, to: size.height, by: 22) {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 10)), with: .color(.white.opacity(0.26)))
                }
            } else {
                for i in 0..<14 {
                    let x = CGFloat((i * 71 + 32) % 101) / 100 * size.width
                    let y = CGFloat((i * 43 + 5) % 103) / 102 * size.height
                    let r = CGFloat(2 + i % 5)
                    if p.pattern == .fizz {
                        let circle = Path(ellipseIn: CGRect(x: x-r*2, y: y-r*2, width: r*4, height: r*4))
                        context.fill(circle, with: .color(.white.opacity(0.22)))
                        context.stroke(circle, with: .color(.white.opacity(0.55)), lineWidth: 1.2)
                    } else {
                        let star = Text(Image(systemName: "sparkle")).font(.system(size: r * 2.3)).foregroundColor(.white.opacity(0.83))
                        context.draw(context.resolve(star), at: CGPoint(x: x, y: y))
                    }
                }
                if p.pattern == .dream {
                    for i in 0..<9 {
                        let r = CGFloat(24 + i * 17 % 31)
                        let x = size.width * CGFloat(i) / 8
                        context.fill(Path(ellipseIn: CGRect(x: x-r, y: size.height-r+12, width: r*2, height: r*2)),
                                     with: .color(.white.opacity(0.38)))
                    }
                }
            }
        }
    }
}
