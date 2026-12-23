import AppKit

/// Template images for the menu bar. Alpha carries the shading so macOS can tint them for light and dark bars.
enum MenuArt {
    private static let digits = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    /// A gauge filled to `fraction`. Batteries get a terminal nub and, while charging, a bolt.
    static func gauge(_ fraction: Double?, battery: Bool, charging: Bool = false, text: String? = nil) -> NSImage {
        let inside = text.map { NSAttributedString(string: $0, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.black]) }
        let bodyWidth: CGFloat = inside.map { max(25, $0.size().width + 8) } ?? (battery ? 23 : 21)
        let bodyHeight: CGFloat = inside == nil ? (battery ? 11 : 8) : 12.5
        let size = NSSize(width: bodyWidth + (battery ? 3 : 1), height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let body = NSRect(x: 0.5, y: (16 - bodyHeight) / 2, width: bodyWidth, height: bodyHeight)
            let radius = min(3.5, bodyHeight / 2)
            NSColor.black.withAlphaComponent(0.45).setStroke()
            let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            outline.lineWidth = 1
            outline.stroke()
            if battery {
                NSColor.black.withAlphaComponent(0.45).setFill()
                NSBezierPath(roundedRect: NSRect(x: body.maxX + 0.8, y: 6, width: 1.7, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
            }
            if let fraction {
                let track = body.insetBy(dx: 2, dy: 2)
                let fill = NSRect(x: track.minX, y: track.minY, width: max(1.5, track.width * min(1, max(0, fraction))), height: track.height)
                NSColor.black.withAlphaComponent(inside == nil ? 1 : 0.32).setFill()
                NSBezierPath(roundedRect: fill, xRadius: max(0.5, radius - 1.5), yRadius: max(0.5, radius - 1.5)).fill()
            }
            if let inside {
                let box = inside.size()
                inside.draw(at: NSPoint(x: body.midX - box.width / 2, y: body.midY - box.height / 2 + 0.3))
            } else if charging, let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .bold)) {
                let rect = NSRect(x: body.midX - bolt.size.width / 2, y: body.midY - bolt.size.height / 2,
                                  width: bolt.size.width, height: bolt.size.height)
                // Cut a gap around the bolt so it reads over both the filled and empty parts.
                bolt.draw(in: rect.insetBy(dx: -1.2, dy: -1.2), from: .zero, operation: .destinationOut, fraction: 1)
                bolt.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static func ring(_ fraction: Double?) -> NSImage {
        let image = NSImage(size: NSSize(width: 15, height: 16), flipped: false) { _ in
            let center = NSPoint(x: 7.5, y: 8), radius: CGFloat = 5.6
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2.4
            NSColor.black.withAlphaComponent(0.28).setStroke()
            track.stroke()
            if let fraction, fraction > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                              endAngle: 90 - 360 * CGFloat(min(1, fraction)), clockwise: true)
                arc.lineWidth = 2.4
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// A status item keeps only the picture's own description. SwiftUI's accessibility label does not reach it.
    static func named(_ image: NSImage, _ name: String) -> NSImage {
        // Drawings are cached and shared, so the name goes on a copy.
        guard let copy = image.copy() as? NSImage else { return image }
        copy.accessibilityDescription = name
        return copy
    }

    /// The picture a status item showed last, returned again while `key` is the same. Every sample runs the item's label,
    /// and a new image object, even one that looks the same, makes macOS redraw the item and each copy it keeps of it.
    @MainActor private static var shown = [String: (key: String, image: NSImage?)]()
    @MainActor static func stable(_ slot: String, key: String, _ make: () -> NSImage?) -> NSImage? {
        if let last = shown[slot], last.key == key { return last.image }
        let image = make()
        shown[slot] = (key, image)
        return image
    }

    static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
    }

    /// Several icon and value pairs drawn as one status item, so they stay in order and in one place.
    static func strip(_ parts: [(icon: NSImage?, text: String)]) -> NSImage {
        let texts = parts.map { NSAttributedString(string: $0.text, attributes: [.font: digits, .foregroundColor: NSColor.black]) }
        let widths = zip(parts, texts).map { part, text in
            (part.icon.map { $0.size.width + 3 } ?? 0) + ceil(text.size().width)
        }
        let width = max(1, widths.reduce(0, +) + CGFloat(max(0, parts.count - 1)) * 9)
        let image = NSImage(size: NSSize(width: width, height: 16), flipped: false) { _ in
            var x: CGFloat = 0
            for (index, part) in parts.enumerated() {
                if let icon = part.icon {
                    let scale = min(1, 15 / max(icon.size.height, 1))
                    let size = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
                    icon.draw(in: NSRect(x: x, y: (16 - size.height) / 2, width: size.width, height: size.height))
                    x += size.width + 3
                }
                let text = texts[index]
                text.draw(at: NSPoint(x: x, y: (16 - text.size().height) / 2))
                x += ceil(text.size().width) + 9
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
