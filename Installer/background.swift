// Draws the installer window background into Installer/background.tiff (1x and 2x in one file).
// The icon positions must match icon_locations in Installer/settings.py; Finder draws the icons and names on top.
//   swiftc -o build/dmg-background Installer/background.swift && build/dmg-background
import AppKit

let width: CGFloat = 660, height: CGFloat = 400
let appPoint = CGPoint(x: 170, y: 200), folderPoint = CGPoint(x: 490, y: 200) // From the top, as in settings.py
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

// The light theme in Sources/Theme.swift.
let paper = NSColor(red: 0.994, green: 0.975, blue: 0.938, alpha: 1)
let canvas = NSColor(red: 0.937, green: 0.878, blue: 0.792, alpha: 1)
let ink = NSColor(red: 0.265, green: 0.176, blue: 0.113, alpha: 1)
let muted = NSColor(red: 0.45, green: 0.36, blue: 0.29, alpha: 1)
let walnut = NSColor(red: 0.41, green: 0.243, blue: 0.145, alpha: 1)
let gold = NSColor(red: 0.94, green: 0.74, blue: 0.43, alpha: 1)

func render(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }
    // AppKit measures from the bottom; Finder and settings.py from the top.
    func y(_ top: CGFloat) -> CGFloat { height - top }

    NSGradient(starting: canvas, ending: paper)!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
    for p in [appPoint, folderPoint] {
        paper.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x - 84, y: y(p.y) - 84, width: 168, height: 168)).fill()
    }
    let from = appPoint.x + 80, to = folderPoint.x - 80, mid = (from + to) / 2
    let arc = NSBezierPath()
    arc.move(to: CGPoint(x: from, y: y(appPoint.y)))
    arc.curve(to: CGPoint(x: to - 6, y: y(appPoint.y)), controlPoint1: CGPoint(x: mid - 30, y: y(appPoint.y - 36)),
              controlPoint2: CGPoint(x: mid + 30, y: y(appPoint.y - 36)))
    arc.lineWidth = 3
    arc.lineCapStyle = .round
    arc.setLineDash([0.5, 9], count: 2, phase: 0)
    walnut.setStroke()
    arc.stroke()
    let head = NSBezierPath()
    head.move(to: CGPoint(x: to - 18, y: y(appPoint.y - 11)))
    head.line(to: CGPoint(x: to - 2, y: y(appPoint.y + 1)))
    head.line(to: CGPoint(x: to - 19, y: y(appPoint.y + 10)))
    head.lineWidth = 3.5
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, top: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
        let attributes: [NSAttributedString.Key: Any] = [.font: weight == .bold ? rounded : font, .foregroundColor: color, .paragraphStyle: style]
        NSAttributedString(string: s, attributes: attributes).draw(in: NSRect(x: 0, y: y(top) - size * 1.6, width: width, height: size * 1.6))
    }
    text("DachsHouse", size: 24, weight: .bold, color: ink, top: 34)
    text("앱을 응용 프로그램 폴더로 끌어 놓으면 설치됩니다", size: 13, weight: .regular, color: muted, top: 70)
    text("이미 설치되어 있으면 새 버전으로 바꿉니다", size: 12, weight: .regular, color: muted, top: height - 58)
    gold.setFill()
    NSBezierPath(roundedRect: NSRect(x: width / 2 - 18, y: y(height - 30) - 3, width: 36, height: 3), xRadius: 1.5, yRadius: 1.5).fill()

    if let dog = NSImage(contentsOf: root.appendingPathComponent("Resources/Dachs-peek.png")) {
        let w: CGFloat = 92, h = w * dog.size.height / dog.size.width
        dog.draw(in: NSRect(x: width - w - 14, y: 8, width: w, height: h))
    }
    return rep
}

let reps = [render(scale: 1), render(scale: 2)]
let output = root.appendingPathComponent("Installer/background.tiff")
try NSBitmapImageRep.tiffRepresentationOfImageReps(in: reps, using: .lzw, factor: 0)!.write(to: output)
print("Generated " + output.path)
