import SwiftUI

// Each finish owns its contrast and chart colors, independent of the host Mac's appearance.
struct WidgetPaint {
    let base, end, ink, primary, secondary, tertiary: Color
    let font: Font.Design
    let radius: CGFloat
    let dark: Bool
    let pattern: Pattern
    enum Pattern {
        case plain, dots, grid, scan, glow, glass, gingham, fizz, dream, neon
        // One drawing per app theme, in the skin's own chart colors.
        case weave, waves, ridge, ripple, contour, horizon, petal, prism
        var themed: Bool { [.weave, .waves, .ridge, .ripple, .contour, .horizon, .petal, .prism].contains(self) }
    }
    /// Background start and end, text, then the three chart colors. Kept for the contrast checks.
    let rgb: [Int]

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
        rgb = [base, end, ink, first, second, third]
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
        case .house: return resolved(night: false).paint
        case .monoDay: return WidgetPaint(0xF6F8FA, 0xD9DCE4, 0x24262C, 0x2D3037, 0x3B5E81, 0x795033, .default, 20, .weave)
        case .monoNight: return WidgetPaint(0x2E3036, 0x111316, 0xF2F3F5, 0xDADEE6, 0xADD2F8, 0xEABD9F, .default, 20, .weave)
        case .oceanDay: return WidgetPaint(0xF2F9FE, 0xC3E1FB, 0x15273E, 0x094E97, 0x016869, 0x654A8F, .rounded, 24, .waves)
        case .oceanNight: return WidgetPaint(0x193348, 0x051421, 0xEDF4FD, 0xADD1FE, 0x71E3E3, 0xD1B9FE, .rounded, 24, .waves)
        case .nordicDay: return WidgetPaint(0xF0F9FF, 0xC6E1F1, 0x0E2B34, 0x125B70, 0x016C46, 0x754481, .default, 18, .ridge)
        case .nordicNight: return WidgetPaint(0x1C3341, 0x07141C, 0xECF5F9, 0x99D9EF, 0x8EE3B6, 0xE6B1F2, .default, 18, .ridge)
        case .mintDay: return WidgetPaint(0xEEFBF8, 0xBFE6DD, 0x042D28, 0x005D54, 0x2B5C97, 0x8E3E3A, .rounded, 26, .ripple)
        case .mintNight: return WidgetPaint(0x113831, 0x021713, 0xEBF6F4, 0x76E4D4, 0xADD1FE, 0xFEB0A9, .rounded, 26, .ripple)
        case .forestDay: return WidgetPaint(0xF3FAF1, 0xCEE4C9, 0x152D1A, 0x1D5B30, 0x864900, 0x006191, .rounded, 22, .contour)
        case .forestNight: return WidgetPaint(0x243620, 0x0B1609, 0xEEF6EF, 0x95E3A6, 0xFFBE8A, 0x8DD0FF, .rounded, 22, .contour)
        case .sunsetDay: return WidgetPaint(0xFEF6F0, 0xF4D6BD, 0x3A1E11, 0x913E10, 0x873E63, 0x555095, .serif, 21, .horizon)
        case .sunsetNight: return WidgetPaint(0x422A14, 0x1D0F03, 0xFCF1EC, 0xFFBC9E, 0xFFB4D7, 0xC1C0FE, .serif, 21, .horizon)
        case .roseDay: return WidgetPaint(0xFFF5F6, 0xF7D1D7, 0x391D23, 0x8F2C4B, 0x654A8F, 0x00686C, .rounded, 26, .petal)
        case .roseNight: return WidgetPaint(0x44262C, 0x1E0D10, 0xFCF0F2, 0xFFB7C6, 0xD6C1FF, 0x69DCE2, .rounded, 26, .petal)
        case .irisDay: return WidgetPaint(0xF7F7FE, 0xDBD8F9, 0x25223C, 0x523E9F, 0x873E63, 0x046677, .default, 24, .prism)
        case .irisNight: return WidgetPaint(0x302C47, 0x121020, 0xF3F2FC, 0xCAC6FF, 0xFFB4D7, 0x6ED9F2, .default, 24, .prism)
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
            } else if p.pattern.themed {
                WidgetMotif(p: p, scenic: scenic)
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

/// Backgrounds of the theme skins. Drawn faint behind charts and stronger in the layouts that show a scene.
private struct WidgetMotif: View {
    let p: WidgetPaint
    let scenic: Bool

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let k = (p.dark ? 1.2 : 1) * (scenic ? 1.7 : 1)
            let whole = Path(CGRect(origin: .zero, size: size))
            switch p.pattern {
            case .weave:
                var lines = Path()
                for x in stride(from: -h, to: w, by: 6) {
                    lines.move(to: CGPoint(x: x, y: h))
                    lines.addLine(to: CGPoint(x: x + h, y: 0))
                }
                context.stroke(lines, with: .color(p.ink.opacity(0.05 * k)), lineWidth: 0.6)
                let shine = Gradient(colors: [.clear, .white.opacity(p.dark ? 0.07 : 0.5), .clear])
                context.fill(whole, with: .linearGradient(shine, startPoint: CGPoint(x: w * 0.1, y: 0),
                                                          endPoint: CGPoint(x: w * 0.1 + h * 1.1, y: h)))
            case .waves:
                for layer in 0..<3 {
                    let base = h * (0.6 + 0.13 * CGFloat(layer))
                    var wave = Path()
                    wave.move(to: CGPoint(x: 0, y: h))
                    for x in stride(from: 0, through: w + 4, by: 4) {
                        let turn = Double(x / max(w, 1)) * .pi * (2.2 + Double(layer) * 0.7) + Double(layer) * 1.9
                        wave.addLine(to: CGPoint(x: x, y: base + h * 0.06 * sin(turn)))
                    }
                    wave.addLine(to: CGPoint(x: w + 4, y: h))
                    context.fill(wave, with: .color([p.secondary, p.primary, p.tertiary][layer].opacity(0.1 * k)))
                }
            case .ridge:
                if scenic {
                    let moon = CGRect(x: w * 0.8, y: h * 0.16, width: h * 0.16, height: h * 0.16)
                    context.fill(Path(ellipseIn: moon), with: .color(p.ink.opacity(0.09 * k)))
                }
                for layer in 0..<3 {
                    let base = h * (0.56 + 0.15 * CGFloat(layer)), peaks = 6 + layer * 2
                    var range = Path()
                    range.move(to: CGPoint(x: 0, y: h))
                    for i in 0...peaks {
                        let lift = CGFloat((i * 37 + layer * 53) % 17) / 16
                        range.addLine(to: CGPoint(x: w * CGFloat(i) / CGFloat(peaks),
                                                  y: base - (i.isMultiple(of: 2) ? 0 : h * (0.08 + 0.14 * lift))))
                    }
                    range.addLine(to: CGPoint(x: w, y: h))
                    context.fill(range, with: .color(p.primary.opacity(0.085 * k)))
                }
            case .ripple:
                let center = CGPoint(x: w * 0.9, y: h * 1.04)
                for i in 1...7 {
                    let r = h * 0.2 * CGFloat(i)
                    let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    context.stroke(ring, with: .color(p.primary.opacity((0.17 - 0.018 * Double(i)) * k)), lineWidth: 1.2)
                }
                for i in 0..<(scenic ? 5 : 0) {
                    let r = CGFloat(3 + i % 3 * 2)
                    let spot = CGPoint(x: w * (0.08 + 0.11 * CGFloat(i)), y: h * (0.14 + CGFloat(i * 29 % 13) / 80))
                    context.fill(Path(ellipseIn: CGRect(x: spot.x - r, y: spot.y - r, width: r * 2, height: r * 2)),
                                 with: .color(p.secondary.opacity(0.07 * k)))
                }
            case .contour:
                for (cx, cy, phase) in [(0.88, 0.14, 0.4), (0.1, 0.98, 2.1)] {
                    for ring in 1...6 {
                        let r = h * 0.115 * CGFloat(ring)
                        var line = Path()
                        for step in 0...72 {
                            let a = Double(step) / 72 * 2 * .pi
                            let wobble = 1 + 0.1 * sin(3 * a + phase + Double(ring) * 0.5) + 0.05 * sin(5 * a - phase)
                            let point = CGPoint(x: w * cx + r * 1.25 * wobble * cos(a), y: h * cy + r * wobble * sin(a))
                            if step == 0 { line.move(to: point) } else { line.addLine(to: point) }
                        }
                        context.stroke(line, with: .color(p.primary.opacity(0.14 * k)), lineWidth: 0.9)
                    }
                }
            case .horizon:
                let r = h * 0.44, center = CGPoint(x: w * 0.8, y: h * 0.9)
                context.fill(whole, with: .radialGradient(Gradient(colors: [p.primary.opacity(0.2 * k), .clear]),
                                                          center: center, startRadius: 0, endRadius: r * 2.3))
                var sun = context
                sun.clip(to: Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)))
                // Behind a chart the bands cross the labels, so they stay fainter there.
                let band = scenic ? k : k * 0.55
                let fill = Gradient(colors: [p.secondary.opacity(0.2 * band), p.primary.opacity(0.24 * band)])
                // The gaps widen toward the horizon.
                for i in 0..<6 {
                    let top = center.y - r + r * 0.2 * CGFloat(i), gap = 1.5 + CGFloat(i) * 1.4
                    sun.fill(Path(CGRect(x: 0, y: top, width: w, height: max(1, r * 0.2 - gap))),
                             with: .linearGradient(fill, startPoint: CGPoint(x: 0, y: center.y - r), endPoint: CGPoint(x: 0, y: h)))
                }
            case .petal:
                for i in 0..<6 {
                    var layer = context
                    layer.translateBy(x: w * 0.9, y: h * 1.02)
                    layer.rotate(by: .degrees(-16 - Double(i) * 27))
                    let petal = Path(ellipseIn: CGRect(x: 0, y: -h * 0.16, width: h * 0.8, height: h * 0.32))
                    layer.fill(petal, with: .color((i.isMultiple(of: 2) ? p.primary : p.secondary).opacity(0.075 * k)))
                    layer.stroke(petal, with: .color(p.primary.opacity(0.1 * k)), lineWidth: 0.7)
                }
            case .prism:
                let glow = (p.dark ? 0.3 : 0.13) * (scenic ? 1.4 : 1)
                let lights = [(p.primary, CGPoint(x: w, y: 0), w * 0.62), (p.secondary, CGPoint(x: 0, y: h), w * 0.5),
                              (p.tertiary, CGPoint(x: w * 0.62, y: h * 1.1), w * 0.4)]
                for (color, center, radius) in lights {
                    context.fill(whole, with: .radialGradient(Gradient(colors: [color.opacity(glow), .clear]),
                                                              center: center, startRadius: 0, endRadius: radius))
                }
                for i in 0..<3 {
                    let x = w * (0.34 + 0.2 * CGFloat(i)), width = h * (0.1 + 0.05 * CGFloat(i))
                    var facet = Path()
                    facet.move(to: CGPoint(x: x, y: 0))
                    facet.addLine(to: CGPoint(x: x + width, y: 0))
                    facet.addLine(to: CGPoint(x: x + width - h * 0.6, y: h))
                    facet.addLine(to: CGPoint(x: x - h * 0.6, y: h))
                    context.fill(facet, with: .color(.white.opacity(p.dark ? 0.03 : 0.3)))
                }
            default: break
            }
        }
    }
}
