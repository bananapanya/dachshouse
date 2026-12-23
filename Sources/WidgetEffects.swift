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
        Group {
            if visible && !reduceMotion && !lowPower && !asleep {
                // Paws and twinkles only fade, over seconds. Half the frames look the same and redraw the canvas half as often.
                TimelineView(.animation(minimumInterval: effect == .paws || effect == .twinkle ? 0.2 : 0.1)) { tick in
                    drawing(tick.date.timeIntervalSinceReferenceDate)
                }
            } else {
                drawing(0)
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
        .background(WindowVisibility { visible = $0 })
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in asleep = true }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in asleep = false }
    }

    private func drawing(_ t: Double) -> some View {
        let color: Color = paint.dark ? .white : paint.primary
        return Canvas { context, size in
            if effect == .sheen {
                let x = size.width * (0.5 + 0.85 * sin(t * 0.44))
                let shine = Gradient(colors: [.clear, .white.opacity(paint.dark ? 0.12 : 0.48), .clear])
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(shine, startPoint: .init(x: x - 64, y: 0), endPoint: .init(x: x + 64, y: 54)))
                return
            }
            let count = effect == .paws ? 7 : size.width > 180 ? 24 : 14
            let symbol = effect == .paws ? "pawprint.fill" : effect == .snow ? "snowflake" : "sparkle"
            let glyph = context.resolve(Text(Image(systemName: symbol)).font(.system(size: 16)).foregroundColor(color))
            for i in 0..<count {
                let seed = Double(i)
                let phase = (seed * 0.38197 + 0.14 + t / (12 + Double(i % 7))).truncatingRemainder(dividingBy: 1)
                let x = (seed * 0.61803 + 0.08).truncatingRemainder(dividingBy: 1) * size.width
                let y = (seed * 0.317 + 0.12).truncatingRemainder(dividingBy: 1) * size.height
                let drift = 6 * sin(t * 0.64 + seed)
                let r = CGFloat(3 + (i * 3) % 5)
                var layer = context
                switch effect {
                case .bubbles:
                    let c = CGPoint(x: x + drift, y: (size.height + 24) * (1 - phase) - 12)
                    layer.opacity = 0.28 * sin(phase * .pi)
                    let bubble = Path(ellipseIn: CGRect(x: c.x-r, y: c.y-r, width: r*2, height: r*2))
                    layer.stroke(bubble, with: .color(color), lineWidth: 0.8)
                    layer.fill(Path(ellipseIn: CGRect(x: c.x-r*0.45, y: c.y-r*0.58, width: 2, height: 2)), with: .color(color))
                case .paws:
                    let offset = i.isMultiple(of: 2) ? -8.0 : 8.0
                    layer.translateBy(x: (seed + 0.4) * size.width / Double(count), y: size.height * (0.78 - seed * 0.094) + offset)
                    layer.rotate(by: .degrees(53))
                    layer.opacity = 0.06 + 0.20 * max(0, cos(t * 1.1 - seed * 0.7))
                    layer.draw(glyph, at: .zero)
                case .twinkle, .snow:
                    let falling = effect == .snow
                    let c = CGPoint(x: x + (falling ? drift : 0), y: falling ? phase * (size.height + 24) - 12 : y)
                    layer.opacity = falling ? 0.24 : 0.16 + 0.15 * sin(t * 1.3 + seed)
                    layer.draw(glyph, in: CGRect(x: c.x-r, y: c.y-r, width: r*2, height: r*2))
                case .still, .sheen: break
                }
            }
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
