import Foundation
import ImageIO

enum DachsFinish: Hashable { case color, black, white }

// Row-major positions in the 4 × 4 sheets. Every cell is a complete drawing,
// including the blink. All four ages use the same exposure sheet.
enum DachsCel: Int, CaseIterable {
    case asleep, awake, lift, halfway
    case alert, blink, sniff, perk
    case breathe, yawn, lean, rise
    case bow, wag, peek, settle
}

// Key times are in seconds. Each index points to a whole, registered drawing.
struct DachsSequence {
    static let strideFrames = 24
    typealias Key = (time: Double, index: Int)
    let duration: Double
    let keys: [Key]

    // The first frame is also the still for Reduce Motion. Hold a drawing
    // until its next cue. Short accents lead into longer, quiet poses.
    init(_ movement: WidgetMovement) {
        let poses: [(Double, DachsCel)]
        switch movement {
        case .run:
            duration = 1
            keys = (0..<Self.strideFrames).map { (Double($0)/Double(Self.strideFrames), $0) }
            return
        case .listen:
            duration = 7
            poses = [
                (0, .alert), (0.68, .sniff), (0.82, .perk), (1.04, .sniff), (1.45, .alert),
                (2.42, .blink), (2.56, .alert), (3.95, .sniff), (4.22, .perk),
                (4.39, .sniff), (4.53, .perk), (4.70, .sniff), (5.18, .alert),
                (5.76, .blink), (5.92, .alert), (6.68, .sniff)
            ]
        case .rest:
            duration = 10
            poses = [
                (0, .asleep), (1.20, .breathe), (2.54, .asleep), (3.88, .breathe),
                (5.12, .asleep), (6.24, .awake), (6.72, .asleep), (7.10, .breathe),
                (8.32, .asleep), (9.22, .breathe)
            ]
        case .stretch:
            duration = 6
            poses = [
                (0, .bow), (0.38, .wag), (0.69, .bow), (0.94, .wag),
                (1.50, .peek), (1.82, .rise), (1.95, .lean), (2.10, .settle),
                (2.36, .halfway), (2.50, .alert), (3.10, .blink), (3.27, .alert),
                (4.12, .halfway), (4.26, .lift), (4.63, .lean), (4.80, .rise),
                (4.95, .bow), (5.68, .wag)
            ]
        case .day:
            duration = 18
            poses = [
                (0, .asleep), (1.42, .breathe), (2.85, .awake), (3.33, .lift),
                (3.46, .halfway), (3.60, .alert), (4.26, .blink), (4.41, .alert),
                (5.08, .sniff), (5.24, .perk), (5.44, .sniff), (5.93, .alert),
                (6.81, .blink), (6.95, .alert), (7.43, .halfway), (7.61, .lift),
                (7.90, .yawn), (8.66, .lift), (9.04, .lean), (9.22, .rise),
                (9.38, .bow), (9.80, .wag), (10.08, .bow), (10.34, .wag),
                (10.94, .peek), (11.34, .rise), (11.48, .lean), (11.62, .settle),
                (12.12, .halfway), (12.29, .alert), (13.10, .sniff), (13.36, .alert),
                (13.89, .blink), (14.12, .alert), (14.85, .halfway), (15.02, .lift),
                (15.28, .awake), (15.89, .asleep), (17.05, .breathe)
            ]
        }
        keys = poses.map { ($0.0, $0.1.rawValue) }
    }
}

struct DachsSheet {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let width = 320, height = 180
    private let columns: Int
    private let atlas: CGImage
    private let finish: DachsFinish

    init?(age: DachsAge, movement: WidgetMovement, finish: DachsFinish) {
        columns = movement == .run ? 6 : 4
        let prefix = movement == .run ? "Dachs-trot-" : "Dachs-cels-"
        let name = prefix + age.rawValue + (finish == .color ? "" : "-mask")
        #if HOUSE_TESTS
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? URL(fileURLWithPath: "Resources/\(name).png")
        #else
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        #endif
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil),
              sheet.width == Self.width * columns, sheet.height == Self.height * 4 else { return nil }
        atlas = sheet
        self.finish = finish
    }

    func image(at index: Int, width: Int = Self.width) -> CGImage? {
        // Detach each cell so a paused widget or a menu item never retains an atlas.
        guard (0..<(columns * 4)).contains(index), width > 0 else { return nil }
        let crop = CGRect(x: index % columns * Self.width, y: index / columns * Self.height,
                          width: Self.width, height: Self.height)
        let height = width * Self.height / Self.width
        guard let frame = atlas.cropping(to: crop),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: Self.space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high
        context.draw(frame, in: rect)
        if finish == .black {
            context.setBlendMode(.sourceIn)
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(rect)
        }
        return context.makeImage()
    }
}
