// Draws the installer window background into Installer/background.tiff (1x and 2x in one file).
// The layout is the same as DachsRun's. The icon positions must match icon_locations in
// Installer/settings.py; Finder draws the icons and names on top.
//   swiftc -o build/dmg-background Installer/background.swift && build/dmg-background
import AppKit

let width: CGFloat = 660, height: CGFloat = 400
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

// The light theme in Sources/Theme.swift.
let canvas = NSColor(red: 0.937, green: 0.878, blue: 0.792, alpha: 1)
let ink = NSColor(red: 0.265, green: 0.176, blue: 0.113, alpha: 1)
let walnut = NSColor(red: 0.41, green: 0.243, blue: 0.145, alpha: 1)

func render(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // AppKit measures from the bottom; Finder and settings.py from the top.
    NSGradient(starting: canvas, ending: .white)!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
    NSColor.white.withAlphaComponent(0.72).setFill()
    for x: CGFloat in [160, 500] {
        NSBezierPath(roundedRect: NSRect(x: x - 84, y: 94, width: 168, height: 183), xRadius: 26, yRadius: 26).fill()
    }
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 281, y: 201))
    arrow.line(to: CGPoint(x: 379, y: 201))
    arrow.move(to: CGPoint(x: 360, y: 218))
    arrow.line(to: CGPoint(x: 379, y: 201))
    arrow.line(to: CGPoint(x: 360, y: 184))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    walnut.setStroke()
    arrow.stroke()

    func line(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                         .foregroundColor: color, .paragraphStyle: style]
        NSAttributedString(string: text, attributes: attributes).draw(in: NSRect(x: 0, y: y, width: width, height: 45))
    }
    line("DachsHouse", y: 324, size: 30, weight: .bold, color: ink)
    line("앱을 오른쪽 응용 프로그램 폴더로 드래그하세요.", y: 277, size: 15, weight: .medium, color: ink)
    line("Drag DachsHouse into Applications", y: 16, size: 15, weight: .medium, color: walnut)
    return rep
}

let reps = [render(scale: 1), render(scale: 2)]
let output = root.appendingPathComponent("Installer/background.tiff")
try NSBitmapImageRep.tiffRepresentationOfImageReps(in: reps, using: .lzw, factor: 0)!.write(to: output)
print("Generated " + output.path)
