import SwiftUI
import Combine

// Blur belongs to the desktop panel. Swatches and editor previews use the same tint on a solid base.
struct WidgetGlass: NSViewRepresentable {
    let dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 29
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = dark ? .hudWindow : .popover
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

struct WidgetDecoration: View {
    let effect: WidgetEffect
    let paint: WidgetPaint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @HouseState private var visible = false
    @HouseState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @HouseState private var asleep = false

    var body: some View {
        DecorationLayers(effect: effect, paint: paint, moving: visible && !reduceMotion && !lowPower && !asleep)
            .accessibilityHidden(true).allowsHitTesting(false)
            .background(WindowVisibility { visible = $0 })
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in asleep = true }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in asleep = false }
    }
}

// Core Animation moves shapes that are drawn once. Redrawing a canvas ten times a second instead took 5% of a core for each widget.
private struct DecorationLayers: NSViewRepresentable {
    let effect: WidgetEffect
    let paint: WidgetPaint
    let moving: Bool

    func makeNSView(context: Context) -> DecorationStage { DecorationStage(frame: .zero) }
    func updateNSView(_ view: DecorationStage, context: Context) { view.show(effect, paint, moving: moving) }
}

final class DecorationStage: NSView {
    private var effect = WidgetEffect.still
    private var paint: WidgetPaint?
    private(set) var moving = false
    private(set) var shapes = [(layer: CALayer, loops: [CAAnimation])]()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size
        super.setFrameSize(size)
        if changed { rebuild() }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuild()
    }

    func show(_ effect: WidgetEffect, _ paint: WidgetPaint, moving: Bool) {
        if effect != self.effect || paint.rgb != self.paint?.rgb {
            (self.effect, self.paint, self.moving) = (effect, paint, moving)
            rebuild()
        } else if moving != self.moving {
            self.moving = moving
            play()
        }
    }

    /// Without its loops a shape rests where they start, so pausing shows a still picture and playing goes on from it.
    private func play() {
        for (layer, loops) in shapes {
            layer.removeAllAnimations()
            guard moving else { continue }
            for loop in loops { layer.add(loop, forKey: (loop as? CAPropertyAnimation)?.keyPath) }
        }
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        shapes.forEach { $0.layer.removeFromSuperlayer() }
        shapes = []
        guard let paint, bounds.width > 0, bounds.height > 0 else { return }
        let color = paint.dark ? NSColor.white : NSColor(paint.primary)
        switch effect {
        case .still: break
        case .sheen: addSheen(paint.dark ? 0.12 : 0.48)
        case .paws: addPaws(color)
        case .twinkle, .snow, .bubbles: addMotes(color)
        }
        play()
    }

    private func add(_ picture: CGImage?, size: CGSize, at center: CGPoint, opacity: Double = 1, loops: [CAAnimation]) -> CALayer {
        let shape = CALayer()
        shape.contents = picture
        shape.contentsGravity = .resizeAspect
        shape.bounds.size = size
        shape.position = center
        shape.opacity = Float(opacity)
        layer?.addSublayer(shape)
        shapes.append((shape, loops))
        return shape
    }

    /// A band of light that swings across the widget and out on either side.
    private func addSheen(_ strength: Double) {
        let run = CGSize(width: 128, height: 54), height = bounds.height
        // The band leans, so its picture is as wide as the band and the lean together.
        let lean = height * run.height / run.width
        let size = CGSize(width: run.width + run.height * run.height / run.width + lean, height: height)
        let light = picture(size) { context in
            let colors = [0, strength, 0].map { CGColor(gray: 1, alpha: $0) } as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: colors, locations: nil) else { return }
            let middle = CGPoint(x: size.width / 2, y: height / 2)
            context.drawLinearGradient(gradient, start: CGPoint(x: middle.x - run.width / 2, y: middle.y + run.height / 2),
                                       end: CGPoint(x: middle.x + run.width / 2, y: middle.y - run.height / 2), options: [])
        }
        let reach = bounds.width * 0.85
        // Its line through the middle of the widget leans the same way, so the center sits half the lean off.
        let center = CGPoint(x: bounds.midX - (height - run.height) / 2 * run.height / run.width, y: bounds.midY)
        _ = add(light, size: size, at: center, loops: [Self.swing("transform.translation.x", -reach...reach, speed: 0.44, phase: 0)])
    }

    private func addPaws(_ color: NSColor) {
        let count = 7, paw = glyph("pawprint.fill", color)
        for i in 0..<count {
            let seed = Double(i), phase = -seed * 0.7
            let top = bounds.height * (0.78 - seed * 0.094) + (i.isMultiple(of: 2) ? -8 : 8)
            let center = CGPoint(x: (seed + 0.4) * bounds.width / Double(count), y: bounds.height - top)
            func opacity(_ angle: Double) -> Double { 0.06 + 0.20 * max(0, cos(angle)) }
            let shape = add(paw.image, size: paw.size, at: center, opacity: opacity(phase),
                            loops: [Self.loop("opacity", (0...24).map { opacity(Double($0) / 24 * 2 * .pi) }, seconds: 2 * .pi / 1.1, start: phase / (2 * .pi))])
            shape.setAffineTransform(CGAffineTransform(rotationAngle: -53 * .pi / 180))
        }
    }

    private func addMotes(_ color: NSColor) {
        let star = effect == .bubbles ? nil : glyph(effect == .snow ? "snowflake" : "sparkle", color).image
        for i in 0..<(bounds.width > 180 ? 24 : 14) {
            let seed = Double(i), radius = CGFloat(3 + (i * 3) % 5)
            let x = (seed * 0.61803 + 0.08).truncatingRemainder(dividingBy: 1) * bounds.width
            let size = CGSize(width: radius * 2, height: radius * 2)
            if effect == .twinkle {
                let y = (seed * 0.317 + 0.12).truncatingRemainder(dividingBy: 1) * bounds.height
                _ = add(star, size: size, at: CGPoint(x: x, y: bounds.height - y), opacity: 0.16 + 0.15 * sin(seed),
                        loops: [Self.swing("opacity", 0.01...0.31, speed: 1.3, phase: seed)])
                continue
            }
            // Snow falls and bubbles rise from just outside one edge to just outside the other.
            let phase = (seed * 0.38197 + 0.14).truncatingRemainder(dividingBy: 1), seconds = 12 + Double(i % 7)
            let travel = effect == .snow ? [bounds.height + 12, -12] : [-12, bounds.height + 12]
            var loops: [CAAnimation] = [Self.loop("position.y", travel.map(Double.init), seconds: seconds, start: phase),
                                        Self.swing("transform.translation.x", -6...6, speed: 0.64, phase: seed)]
            func fade(_ phase: Double) -> Double { effect == .snow ? 0.24 : 0.28 * sin(phase * .pi) }
            if effect == .bubbles { loops.append(Self.loop("opacity", (0...12).map { fade(Double($0) / 12) }, seconds: seconds, start: phase)) }
            let shape = add(star ?? bubble(radius, color), size: effect == .snow ? size : CGSize(width: size.width + 2, height: size.height + 2),
                            at: CGPoint(x: x, y: travel[0] + (travel[1] - travel[0]) * phase), opacity: fade(phase), loops: loops)
            shape.setAffineTransform(CGAffineTransform(translationX: 6 * sin(seed), y: 0))
        }
    }

    // MARK: Loops

    // These drift over seconds. More frames than this look the same and keep the display busy.
    private static func paced<Loop: CAPropertyAnimation>(_ loop: Loop, seconds: Double, start: Double) -> Loop {
        loop.duration = seconds
        loop.repeatCount = .infinity
        loop.timeOffset = (start - start.rounded(.down)) * seconds * (loop.autoreverses ? 2 : 1)
        loop.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
        return loop
    }
    /// Values at even steps through a loop that begins `start` of the way in.
    private static func loop(_ key: String, _ values: [Double], seconds: Double, start: Double) -> CAAnimation {
        let loop = CAKeyframeAnimation(keyPath: key)
        loop.values = values
        return paced(loop, seconds: seconds, start: start)
    }
    /// The middle of `range` plus half its length times sin(speed × seconds + phase).
    private static func swing(_ key: String, _ range: ClosedRange<Double>, speed: Double, phase: Double) -> CAAnimation {
        let loop = CABasicAnimation(keyPath: key)
        loop.fromValue = range.lowerBound
        loop.toValue = range.upperBound
        loop.autoreverses = true
        loop.timingFunction = CAMediaTimingFunction(controlPoints: 0.3642, 0, 0.6358, 1) // Half a sine wave
        return paced(loop, seconds: .pi / speed, start: phase / (2 * .pi) + 0.25)
    }

    // MARK: Pictures

    private func picture(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        let scale = window?.backingScaleFactor ?? 2
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(context)
        return context.makeImage()
    }
    private func glyph(_ name: String, _ color: NSColor) -> (image: CGImage?, size: CGSize) {
        let look = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular).applying(.init(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return (nil, .zero) }
        let image = picture(symbol.size) { context in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            symbol.draw(in: CGRect(origin: .zero, size: symbol.size))
            NSGraphicsContext.restoreGraphicsState()
        }
        return (image, symbol.size)
    }
    private func bubble(_ radius: CGFloat, _ color: NSColor) -> CGImage? {
        picture(CGSize(width: radius * 2 + 2, height: radius * 2 + 2)) { context in
            context.setStrokeColor(color.cgColor)
            context.setFillColor(color.cgColor)
            context.setLineWidth(0.8)
            context.strokeEllipse(in: CGRect(x: 1, y: 1, width: radius * 2, height: radius * 2))
            context.fillEllipse(in: CGRect(x: 1 + radius * 0.55, y: 1 + radius * 1.58 - 2, width: 2, height: 2))
        }
    }
}

extension WidgetFace {
    var dials: some View {
        let list = style.dialMetrics(hasBattery: data.hasBattery)
        let layout = compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            if compact {
                HStack(spacing: 0) { dial(.cpu); dial(.memory) }
                HStack(spacing: 0) {
                    dial(.disk)
                    if data.hasBattery { dial(.battery) }
                }
            } else {
                ForEach(list, id: \.self) { dial($0) }
            }
        }.padding(.vertical, compact ? 8 : 0)
    }

    private func dial(_ item: WidgetContent) -> some View {
        let diameter: CGFloat = compact ? 48 : 65
        let fraction = data.fraction(item)
        let text = cpuPercent(fraction)
        let tint = data.warning(item) ? p.alert : p.ink.opacity(p.dark ? 0.86 : 0.91)
        let charged = item == .battery && data.battery?.state == .charging
        let name = item == .memory ? "메모리 사용" : item.label
        let label = name + " " + text + (charged ? " 충전 중" : "")
        return VStack(spacing: compact ? 4 : 12) {
            WidgetArc(fraction: fraction, color: tint, paint: p)
                .frame(width: diameter, height: diameter)
                .overlay {
                    Image(systemName: charged ? "battery.100percent.bolt" : item.icon)
                        .font(.system(size: diameter * 0.32, weight: .medium)).foregroundStyle(tint)
                }
            Text(text).font(p.number(compact ? 13 : 17, .medium)).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle()).help(label)
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}
