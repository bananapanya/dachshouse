import AppKit

/// The dog that macOS drew in a menu bar is recognized in every tint, and nothing else passes for it.
@MainActor func checkMenuRunner() throws {
    typealias Look = MenuRunner.Look

    /// As a menu bar shows a picture: a template in one color, and everything dimmed while another display is in use.
    func menuBar(_ picture: NSImage, _ color: NSColor = .white, opacity: CGFloat = 1, scale: Int = 2, moved: CGFloat = 0) -> NSBitmapImageRep {
        let size = NSSize(width: 32 * scale, height: 18 * scale)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        let shown = NSImage(size: size, flipped: false) { rect in
            picture.draw(in: rect)
            if picture.isTemplate {
                color.set()
                rect.fill(using: .sourceIn)
            }
            return true
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        shown.draw(in: NSRect(x: moved * CGFloat(scale), y: 0, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: opacity)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    for pet in [nil, MenuPet.dachshund, .maineCoon] as [MenuPet?] {
        for color in [false, true] {
            let look = Look(age: .adult, color: color, pet: pet), name = "\(pet?.name ?? "닥스") \(color ? "color" : "mono")"
            let picture = look.picture(3)
            try expect(look.empty.size == picture.size && look.empty.isTemplate == picture.isTemplate,
                       "The empty picture of \(name) keeps the item as it was")
            for scale in [1, 2] {
                for (tint, opacity) in [(white, 0.9), (white, 0.25), (black, 0.85)] {
                    let trace = MenuRunner.Trace(of: picture, in: menuBar(picture, tint, opacity: opacity, scale: scale))
                    try expect(trace.map { abs($0.opacity - opacity) < 0.01 && (color || $0.color == tint) } == true,
                               "Find \(name) at \(scale)x with opacity \(opacity)")
                }
                for (other, bitmap) in [("the next drawing", menuBar(look.picture(4), scale: scale)), ("a place one point off", menuBar(picture, scale: scale, moved: 1)),
                                        ("an empty item", menuBar(look.empty, scale: scale))] {
                    try expect(MenuRunner.Trace(of: picture, in: bitmap) == nil, "\(name) at \(scale)x is not \(other)")
                }
            }
        }
    }
    // Two items can run the same animal, one of them in color.
    for pet in [nil] + MenuPet.allCases.map(Optional.some) {
        let looks = [false, true].map { Look(age: .adult, color: $0, pet: pet) }
        for (shown, other) in [(looks[0], looks[1]), (looks[1], looks[0])] {
            for scale in [1, 2] {
                let bitmap = menuBar(shown.picture(0), white, scale: scale)
                try expect(MenuRunner.Trace(of: shown.picture(0), in: bitmap) != nil && MenuRunner.Trace(of: other.picture(0), in: bitmap) == nil,
                           "Tell \(pet?.name ?? "닥스") in color from a template at \(scale)x")
            }
        }
    }

    let mono = Look(age: .adult, color: false, pet: nil), color = Look(age: .adult, color: true, pet: nil)
    let silhouette = color.picture(0).copy() as! NSImage
    silhouette.isTemplate = true
    try expect(MenuRunner.Trace(of: color.picture(0), in: menuBar(silhouette, black)) == nil,
               "The item keeps its own picture if macOS paints a dog in color with one tint")

    try expect(MenuRunner.seen.allSatisfy { MenuRunner.layers(on: $0) } && !MenuRunner.layers(on: MenuRunner.seen.lowerBound - 1) &&
               !MenuRunner.layers(on: MenuRunner.seen.upperBound + 1) && !MenuRunner.layers(on: 14),
               "Layers only run on a macOS whose menu bar was looked at; an older or a newer one draws the items itself")

    var options = MenuOptions(settings: [:])
    try expect(MenuMetric.allCases.allSatisfy { options.runner($0) == nil }, "No dog runs by default")
    options[.cpu] = .runner
    options[.dashboard] = .sprint
    try expect(options.runner(.cpu) == mono && options.runner(.dashboard) == color, "Run the dog in the style that was chosen")
    options.parts = [.memory]
    options.select(.maineCoon, for: .cpu)
    try expect(options.runner(.dashboard) == nil && options.runner(.cpu) == Look(age: .adult, color: false, pet: .maineCoon),
               "Values in the integrated item replace its dog, and another animal keeps running")
}
