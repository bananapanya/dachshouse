// Offline artwork tool. The app only reads the finished PNG sheets.
// See study.md for the coordinate system, source layers and rebuild command.
import CoreGraphics
import Foundation
import ImageIO

enum Age: String, CaseIterable {
    case puppy, young, adult, senior
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func bitmap(_ w: Int, _ h: Int) -> CGContext {
    let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

func save(_ image: CGImage, _ file: String) {
    let out = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: file) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(out, image, nil)
    precondition(CGImageDestinationFinalize(out))
}

struct Layers {
    let body, ear, tail, leg, paw: CGImage
    let age: Age
    let eye: CGPoint
    let bodyWidth, earWidth, tailWidth, legWidth: Double
    let action: Double

    init(_ sheet: CGImage, row: Int) {
        age = Age.allCases[row]
        func layer(_ x: Int, _ w: Int, _ heights: [Int]) -> CGImage {
            sheet.cropping(to: CGRect(x: x, y: 360 * row + 5, width: w, height: heights[row]))!
        }
        body = layer(4, 810, [340, 300, 306, 335])
        let lock = layer(826, 270, [307, 282, 285, 310])
        let tuft = bitmap(lock.width, lock.height)
        tuft.draw(lock, in: CGRect(x: 0, y: 0, width: lock.width, height: lock.height))
        tuft.setBlendMode(.destinationIn)
        let fade = CGGradient(
            colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 1)] as CFArray,
            locations: [0, 1])!
        tuft.drawLinearGradient(
            fade, start: CGPoint(x: 28, y: Double(lock.height) - 21),
            end: CGPoint(x: 76, y: Double(lock.height) - 29),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ear = tuft.makeImage()!
        tail = layer(1112, 330, [278, 256, 266, 285])
        let limb = layer(1457, 204, [239, 233, 230, 243])
        // Two rigid pieces meet at the wrist. Feather their overlap on the
        // original paint, allowing the paw to stay level through contact.
        func part(_ foot: Bool) -> CGImage {
            let w = limb.width
            let h = limb.height
            let c = bitmap(w, h)
            c.draw(limb, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = c.data!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let u = Double(x) / Double(w)
                    let v = Double(y) / Double(h)
                    let t = 0.81 - v + (u - 0.43) * 0.22
                    let round = (0.191 - hypot((u - 0.43) * 0.82, v - 0.81)) / 0.035
                    let opacity =
                        foot
                        ? min((0.205 - t) / 0.105, (0.668 - u) / 0.068)
                        : min(max(min(round, (t + 0.13) / 0.06), (t - 0.055) / 0.09), (0.88 - t) / 0.17)
                    let blend = min(1, max(0, opacity))
                    for i in 0..<4 {
                        let idx = (y * w + x) * 4 + i
                        bytes[idx] = UInt8(Double(bytes[idx]) * blend)
                    }
                }
            }
            return c.makeImage()!
        }
        leg = part(false)
        paw = part(true)
        eye = [CGPoint(x: 84, y: 81), CGPoint(x: 101, y: 50), CGPoint(x: 103, y: 48), CGPoint(x: 105, y: 55)][row]
        bodyWidth = [211, 239, 247, 243][row]
        earWidth = [56, 67, 72, 71][row]
        tailWidth = [68, 75, 76, 74][row]
        legWidth = [46, 48, 50, 48][row]
        action = [1.06, 1.05, 1, 0.79][row]
    }
}

struct Stride {
    let art: Layers
    let c: CGContext
    let step: Int
    var phase: Double { Double(step) / 24 }
    var angle: Double { phase * 2 * Double.pi }
    var beat: Double { angle * 2 }
    var left: Double { (320 - art.bodyWidth - art.tailWidth * 0.63) / 2 + 1.25 * sin(angle) }
    var height: Double { art.bodyWidth * Double(art.body.height) / Double(art.body.width) }
    var top: Double { 144 - height - 5.8 * art.action * cos(beat + 0.24) }
    var pitch: Double { 0.012 * sin(beat - 0.14) }
    var earAngle: Double { -0.17 - art.action * (0.24 * cos(beat - 1.1) + 0.06 * sin(angle)) }
    var tailAngle: Double { -0.14 - art.action * (0.24 * sin(angle - 0.44) + 0.13 * cos(beat - 1.0)) }
    var eye: CGPoint { CGPoint(x: art.eye.x * art.bodyWidth / 810, y: art.eye.y * art.bodyWidth / 810) }

    func local(_ x: Double, _ y: Double, _ theta: Double, _ draw: () -> Void) {
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.rotate(by: theta)
        draw()
        c.restoreGState()
    }

    func draw(_ sprite: CGImage, width: Double, pivotX: Double, pivotY: Double) {
        let h = Double(sprite.height) * width / Double(sprite.width)
        c.saveGState()
        c.scaleBy(x: 1, y: -1)
        c.draw(sprite, in: CGRect(x: -width * pivotX, y: -h * (1 - pivotY), width: width, height: h))
        c.restoreGState()
    }

    func bodySpace(_ draw: () -> Void) {
        local(left + art.bodyWidth / 2, top + height / 2, pitch) {
            c.translateBy(x: -art.bodyWidth / 2, y: -height / 2)
            draw()
        }
    }

    // Evaluate a periodic animation chart at the twelve keys and the in-betweens.
    func track(_ phase: Double, _ keys: [Double]) -> Double {
        let count = keys.count
        let tick = phase * Double(count)
        let k = Int(tick)
        let f = tick - Double(k)
        let a = keys[(k + count - 1) % count]
        let b = keys[k % count]
        let c = keys[(k + 1) % count]
        let d = keys[(k + 2) % count]
        return b + (c - b) * f * f * (3 - 2 * f) + 0.5 * f * (1 - f) * ((c - a) * (1 - f) - (d - b) * f)
    }

    func limb(front: Bool, far: Bool) {
        // Opposite feet share a stance. The phase offset is half a stride.
        let side: Double = far ? -1 : 1
        let offset: Double = front == far ? 6 : 0
        let tick = (phase * 12 + offset).truncatingRemainder(dividingBy: 12)
        let k = tick / 12
        let travel = track(k, [-32, -18, -4, 10, 24, 38, 42, 32, 10, -14, -35, -41])
        let lift = track(k, [0, 0, 0, 0, 0, 5, 15, 22, 26, 25, 18, 8])
        let roll = track(k, [0, 0, 0, 0, 0, -0.22, -0.71, -1.03, -0.76, -0.18, 0.10, 0.07])
        let stride = art.age == .puppy ? 0.74 : (art.age == .senior ? 0.78 : 0.91)
        let f = min(1, max(0, min(tick - 4.5, 12 - tick) * 2))
        let swing = f * f * (3 - 2 * f)
        // Planted paws travel linearly. Roll and lift begin after toe-off.
        let stance = 14 * (tick > 11.5 ? tick - 12 : tick) - 32
        let anchor = left + art.bodyWidth * (front ? 0.292 : 0.84)
        let x = anchor - 1.25 * sin(angle) + side * 3 + stride * (stance + (travel - stance) * swing)
        let pawAngle = swing * roll * (front ? 1.02 : 1.18)
        let y = (far ? 163.0 : 167.0) - art.legWidth * 0.202 - swing * max(0, lift) * (front ? 1 : 0.9)
        let joint = anchor + (front ? 1 : -1) * 8 + (x - anchor) * 0.20
        let bend = atan2(joint - x, max(29, y - top - height + 31)) - 0.32
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        // Keep the painted layers fully joined at the wrist while the toes roll.
        let r = art.legWidth * 0.17
        c.setFillColor(
            red: 1, green: art.age == .senior ? 0.92 : 0.84, blue: art.age == .senior ? 0.83 : 0.69, alpha: 1)
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        local(x, y, bend) { draw(art.leg, width: art.legWidth, pivotX: 0.43, pivotY: 0.81) }
        local(x, y, pawAngle) { draw(art.paw, width: art.legWidth, pivotX: 0.43, pivotY: 0.81) }
        // Let the belly feathering cover the top of each joint during recovery.
        let gradient = CGGradient(
            colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 1)] as CFArray,
            locations: [0, 1])!
        c.setBlendMode(.destinationIn)
        c.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: top + height - 33), end: CGPoint(x: 0, y: top + height - 12),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.endTransparencyLayer()
    }

    func earSpace(_ draw: () -> Void) {
        local(eye.x + art.earWidth * 0.29, eye.y - 4, earAngle, draw)
    }

    func paint() {
        c.saveGState()
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: CGFloat(c.width) / 320, y: -CGFloat(c.height) / 180)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        limb(front: true, far: true)
        limb(front: false, far: true)
        c.setBlendMode(.sourceAtop)
        c.setFillColor(red: 0.48, green: 0.23, blue: 0.08, alpha: 0.28)
        c.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        c.endTransparencyLayer()
        bodySpace {
            local(art.bodyWidth * 0.885, height * 0.63, tailAngle) {
                draw(art.tail, width: art.tailWidth, pivotX: 0.06, pivotY: 0.90)
            }
            draw(art.body, width: art.bodyWidth, pivotX: 0, pivotY: 0)
        }
        limb(front: false, far: false)
        limb(front: true, far: false)
        bodySpace { earSpace { draw(art.ear, width: art.earWidth, pivotX: 0.18, pivotY: 0.08) } }
        c.restoreGState()
    }

    func stencil() {
        c.saveGState()
        c.setBlendMode(.sourceIn)
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: CGFloat(c.width) / 320, y: -CGFloat(c.height) / 180)
        c.setBlendMode(.clear)
        c.setLineCap(.round)
        c.setLineWidth(9)
        bodySpace {
            // Keep a rim of ink between the eye and forehead at 32 menu points.
            c.fillEllipse(in: CGRect(x: eye.x - 4.8, y: eye.y - 3.9, width: 12, height: 12))
            earSpace {
                let w = art.earWidth
                c.move(to: CGPoint(x: -0.03 * w, y: 0.10 * w))
                c.addCurve(
                    to: CGPoint(x: 0.17 * w, y: 0.88 * w),
                    control1: CGPoint(x: 0.08 * w, y: 0.38 * w), control2: CGPoint(x: -0.23 * w, y: 0.51 * w))
                c.strokePath()
            }
        }
        c.restoreGState()
    }
}

@main struct BakeStride {
    static func main() {
        precondition(CommandLine.arguments.count == 3, "Usage: bake-stride input.png output-directory")
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let input = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil)!
        let sheet = CGImageSourceCreateImageAtIndex(input, 0, nil)!
        for (row, age) in Age.allCases.enumerated() {
            let art = Layers(sheet, row: row)
            let atlas = bitmap(6 * 320, 4 * 180)
            let mono = bitmap(6 * 320, 4 * 180)
            for i in 0..<24 {
                let frame = bitmap(960, 540)
                let pose = Stride(art: art, c: frame, step: i)
                pose.paint()
                let rect = CGRect(x: i % 6 * 320, y: (3 - i / 6) * 180, width: 320, height: 180)
                atlas.draw(frame.makeImage()!, in: rect)
                pose.stencil()
                mono.draw(frame.makeImage()!, in: rect)
            }
            // Downsampling can ring by a few alpha levels around the small
            // cutouts. Keep the template strictly inside the painted silhouette.
            let color = atlas.data!.assumingMemoryBound(to: UInt8.self)
            let mask = mono.data!.assumingMemoryBound(to: UInt8.self)
            for i in stride(from: 0, to: mono.bytesPerRow * mono.height, by: 4) {
                let alpha = min(color[i + 3], mask[i + 3])
                for channel in 0...3 { mask[i + channel] = alpha }
            }
            save(atlas.makeImage()!, directory.appendingPathComponent("Dachs-trot-\(age.rawValue).png").path)
            save(mono.makeImage()!, directory.appendingPathComponent("Dachs-trot-\(age.rawValue)-mask.png").path)
        }
    }
}
