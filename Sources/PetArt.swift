import AppKit

enum PetPose: String, Codable, CaseIterable {
    case face, peek, nap, alert, sweat, charge, run
}

@MainActor enum PetArt {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 12 << 20 // Picker tiles are 192 KB each; menu bar and widget faces are a few KB.
        return cache
    }()
    private static func keep(_ image: NSImage, _ key: NSString, _ size: NSSize) {
        cache.setObject(image, forKey: key, cost: Int(size.width * 2 * size.height * 2 * 4))
    }

    static func image(_ pet: MenuPet, pose: PetPose = .face, color: Bool = true,
                      large: Bool = false, frame: Int = 0, age: DachsAge = .adult) -> NSImage {
        if pet == .longhairedDachshund && pose == .run {
            return DachsRunner.image(age: age, color: color, large: large, frame: frame)
        }
        let step = pose == .run ? frame % DachsStride.frames : 0
        let key = "\(pet.rawValue)-\(pose.rawValue)-\(color)-\(large)-\(step)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let size = pose == .run ? NSSize(width: 32, height: 18) : NSSize(width: 24, height: 20)
        let scale: CGFloat = large ? 5 : 1
        let output = NSSize(width: size.width * scale, height: size.height * scale)
        if color, let portrait = PetPortraits.image(pet, pose: pose, size: output) {
            keep(portrait, key, output)
            return portrait
        }
        let phase = Double(step) * 2 * .pi / Double(DachsStride.frames)
        let image = NSImage(size: output, flipped: false) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.translateBy(x: rect.midX, y: rect.maxY)
            let unit = rect.height / (pose == .run ? 60 : 88)
            c.scaleBy(x: unit, y: -unit)
            let art = PetDrawing(c: c, pet: pet, coat: pet.coat, mono: !color)
            // Cut the eyes and muzzle through the whole template, including the torso behind the head.
            if !color { c.beginTransparencyLayer(auxiliaryInfo: nil) }
            if pose == .run {
                art.run(phase)
            } else {
                c.translateBy(x: -50, y: 0)
                art.portrait(pose)
            }
            if !color { c.endTransparencyLayer() }
            return true
        }
        image.isTemplate = !color
        cache.setObject(image, forKey: key)
        return image
    }
}

// Portraits use a 100 × 88 grid. The same paths also supply the runner's head.
struct PetDrawing {
    let c: CGContext
    let pet: MenuPet
    let coat: MenuPet.Coat
    let mono: Bool
    private let silhouette = CGMutablePath()
    var ink: Int { mono ? 0 : 0x34212a }
    let pink = 0xff8e95
    let white = 0xfffefa
    var cat: Bool { pet.isCat }
    var fur: Int { coat.base }
    var patch: Int { coat.marking }
    var bib: Int { coat.bib }
    var shaggy: Bool { [.pomeranian, .maineCoon, .norwegian, .angora, .persian, .ragdoll].contains(pet) }

    func paint(_ rgb: Int, _ opacity: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: opacity)
    }

    func move(_ x: CGFloat, _ y: CGFloat) { c.move(to: CGPoint(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { c.addLine(to: CGPoint(x: x, y: y)) }
    func quad(_ x1: CGFloat, _ y1: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        c.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x1, y: y1))
    }
    func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        c.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
    }

    func fill(_ rgb: Int, _ border: CGFloat = 0, opacity: CGFloat = 1) {
        c.setFillColor(paint(mono ? ink : rgb, opacity))
        if border > 0 {
            c.closePath()
            c.setLineWidth(border)
            c.setStrokeColor(paint(ink))
            c.drawPath(using: .fillStroke)
        } else { c.fillPath() }
    }

    func stroke(_ rgb: Int, _ width: CGFloat) {
        c.setStrokeColor(paint(mono ? ink : rgb))
        c.setLineWidth(width)
        c.strokePath()
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
              _ rgb: Int, _ border: CGFloat = 0, opacity: CGFloat = 1) {
        c.addEllipse(in: CGRect(x: x-w, y: y-h, width: w*2, height: h*2))
        fill(rgb, border, opacity: opacity)
    }

    func both(_ draw: (Bool) -> Void) {
        draw(false)
        c.saveGState()
        c.translateBy(x: 100, y: 0)
        c.scaleBy(x: -1, y: 1)
        draw(true)
        c.restoreGState()
    }

    func portrait(_ pose: PetPose) {
        let sleepy = pose == .nap
        c.saveGState()
        switch pose {
        case .peek:
            c.translateBy(x: 50, y: 48)
            c.rotate(by: -0.13)
            if coat.ears == .feathered { c.scaleBy(x: 0.91, y: 0.88) }
            c.translateBy(x: -50, y: -42)
        case .nap:
            c.translateBy(x: 0, y: 17)
            c.scaleBy(x: 1, y: 0.83)
        case .alert, .sweat, .charge:
            c.translateBy(x: 0, y: 10)
            c.scaleBy(x: 0.88, y: 0.88)
        default: break
        }
        head(sleepy: sleepy, excited: pose == .alert)
        c.restoreGState()
        if sleepy || pose == .peek {
            both { _ in
                if mono {
                    c.setBlendMode(.clear)
                    oval(25, 76, 19, 13, ink)
                    c.setBlendMode(.normal)
                }
                oval(25, 76, 15, 9, bib, 3.5)
                if mono { c.setBlendMode(.clear) }
                move(20, 77); line(20, 82); move(29, 77); line(29, 83)
                stroke(ink, mono ? 4 : 2.5)
                c.setBlendMode(.normal)
            }
        }
        badge(pose)
    }

    func badge(_ pose: PetPose) {
        if mono && [.alert, .charge, .sweat, .nap].contains(pose) {
            c.setBlendMode(.clear)
            oval(91, 17, 20, pose == .nap ? 11 : 29, ink)
            c.setBlendMode(.normal)
        }
        switch pose {
        case .nap:
            move(76, 7); line(92, 7); line(77, 21); line(94, 21)
            stroke(ink, 8)
            move(76, 7); line(92, 7); line(77, 21); line(94, 21)
            stroke(white, 3.5)
        case .sweat:
            move(88, 4); curve(84, 14, 65, 29, 82, 36); curve(101, 41, 102, 26, 88, 4)
            fill(0x62ccff, 4)
            oval(83, 28, 3, 4, white)
        case .charge:
            move(89, 3); line(73, 26); line(84, 26); line(79, 43)
            line(101, 18); line(90, 18); line(97, 3)
            fill(0xffd533, 4)
        case .alert:
            move(83, 5); quad(90, 1, 97, 6); line(93, 26); line(85, 26)
            fill(0xff785b, 4)
            oval(89, 37, 5, 5, 0xff785b, 3.5)
        default: break
        }
    }

    private func outline(_ rgb: Int, _ border: CGFloat, mirrored: Bool = false) {
        if !mono, let path = c.path {
            let transform = mirrored ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0) : .identity
            silhouette.addPath(path, transform: transform)
        }
        fill(rgb, border)
    }

    func head(sleepy: Bool = false, excited: Bool = false, flap: CGFloat = 0) {
        if !mono { c.beginTransparencyLayer(auxiliaryInfo: nil) }
        defer { if !mono { c.endTransparencyLayer() } }
        let round = coat.ears == .cloud || coat.ears == .curls
        let hanging = [.feathered, .long, .drop, .curls, .fold].contains(coat.ears)
        if !hanging { both { ears(right: $0, flap: flap) } }
        // Use a single continuous outline so the coat can be clipped without seams.
        c.beginPath()
        if round {
            move(50, 6)
            bothHalves { path in
                path(39, 0, 29, 6, 28, 12)
                path(18, 9, 10, 17, 13, 26)
                path(3, 29, 0, 42, 8, 48)
                path(0, 58, 9, 69, 18, 68)
                path(18, 78, 30, 82, 37, 77)
                path(40, 82, 45, 83, 50, 83)
            }
        } else if coat.ears == .feathered {
            move(50, 5)
            bothHalves { path in
                path(27, 5, 16, 20, 17, 41)
                path(18, 57, 29, 62, 33, 70)
                path(37, 79, 42, 82, 50, 82)
            }
        } else if shaggy {
            move(50, 13)
            bothHalves { path in
                path(28, 10, 15, 20, 11, 39)
                path(11, 43, 9, 47, 6, 49)
                path(7, 50, 9, 51, 13, 51)
                path(12, 58, 9, 61, 6, 62)
                path(9, 66, 13, 67, 19, 68)
                path(18, 70, 17, 72, 16, 73)
                path(25, 76, 36, 83, 50, 83)
            }
        } else {
            let narrow = (hanging && coat.ears != .fold) || pet == .jindo || pet == .siamese
            let pad: CGFloat = narrow ? 16 : 9
            let top: CGFloat = hanging || coat.ears == .folded || coat.ears == .fold ? 7 : 15
            move(50, top)
            bothHalves { path in
                path(28, top, pad + 4, top+9, pad+1, 40)
                path(pad-6, 63, pad+3, 81, 50, 81)
            }
        }
        c.closePath()
        guard let contour = c.path else { return }
        outline(fur, 4)
        if !mono {
            c.saveGState()
            c.addPath(contour)
            c.clip()
            markings()
            c.addPath(contour)
            c.setLineWidth(12)
            c.setStrokeColor(paint(ink, 0.10))
            c.strokePath()
            c.restoreGState()
            c.addPath(contour)
            stroke(ink, 4)
        }
        if hanging { both { ears(right: $0, flap: flap) } }
        features(sleepy: sleepy, excited: excited)
        if !mono {
            // A light keyline keeps dark coats legible over dark menu bars.
            c.saveGState()
            c.setBlendMode(.destinationOver)
            c.addPath(silhouette)
            stroke(white, 7.5)
            c.restoreGState()
        }
    }

    // Mirror the left contour in reverse order to close the shape at the crown.
    private func bothHalves(_ half: ((_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                                     _ x: CGFloat, _ y: CGFloat) -> Void) -> Void) {
        var reverse = [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]()
        half { a, b, d, e, x, y in
            let from = c.currentPointOfPath
            reverse.append((100-d, e, 100-a, b, 100-from.x, from.y))
            curve(a, b, d, e, x, y)
        }
        for (a, b, d, e, x, y) in reverse.reversed() { curve(a, b, d, e, x, y) }
    }

    private func ears(right: Bool, flap: CGFloat) {
        let ear = pet == .calico && !right ? 0xf59735 : patch
        switch coat.ears {
        case .cloud: break
        case .curls:
            move(20, 23); curve(8, 20, 0, 32, 6, 41)
            curve(-3, 48+flap, 3, 61+flap, 11, 61+flap)
            curve(14, 72+flap, 29, 68+flap, 23, 54)
            quad(18, 44, 24, 34)
            outline(ear, 3.5, mirrored: right)
            move(10, 47); quad(14, 41, 17, 46); stroke(fur, 3)
        case .feathered:
            // The loose fringe swings further than the fold next to the cheek.
            let tip = 81 + flap
            move(31, 13)
            curve(12, 12, 11, 31, 6, 42)
            curve(1, 53, 10, tip-22, 2, tip-14)
            quad(5, tip-11, 9, tip-12)
            quad(8, tip-6, 5, tip-5)
            quad(12, tip+1, 20, tip-7)
            quad(20, tip-2, 17, tip)
            curve(36, tip-1, 27, 57, 24, 48)
            quad(21, 30, 31, 13)
            outline(ear, 3.5, mirrored: right)
            if !mono {
                move(25, 18); curve(8, 30, 20, 48, 9, tip-21)
                curve(26, 49, 15, 35, 25, 18)
                fill(bib)
                move(20, 46); quad(28, tip-17, 13, tip-10)
                quad(20, tip-19, 20, 46)
                fill(fur)
            }
        case .long, .drop:
            let tip: CGFloat = (coat.ears == .long ? 79 : 66) + flap
            move(31, 13)
            curve(13, 10, 7, 26, 5, 42)
            curve(-2, tip-6, 4, tip, 15, tip)
            curve(32, tip-1, 16, 45, 31, 24)
            outline(pet == .dalmatian && right ? fur : ear, 3.5, mirrored: right)
            if !mono {
                move(12, 51); quad(10, 30, 22, 23); quad(15, 38, 12, 51)
                fill(white, opacity: 0.32)
                if pet == .dalmatian && right { oval(12, 46, 6, 8, patch) }
            }
        case .fold:
            move(37, 11); curve(18, 0, 3, 15, 6, 34)
            quad(21, 32, 37, 11)
            outline(ear, 4, mirrored: right)
        case .folded:
            move(40, 15)
            curve(24, 3, 15, 8, 5, 22)
            quad(1, 28, 12, 42)
            quad(24, 36, 40, 15)
            outline(ear, 4, mirrored: right)
        case .bat:
            move(41, 20)
            if pet == .frenchie {
                curve(36, -6, 2, -6, 12, 40)
            } else {
                curve(1, -14, -3, 6, 9, 45)
            }
            outline(fur, 4, mirrored: right)
            move(31, 24); curve(14, 4, 7, 12, 17, 36); fill(pink)
        case .pointed, .cat, .tufted, .small:
            let small = coat.ears == .small
            let x: CGFloat = small ? 15 : (pet == .siamese || pet == .russianBlue ? 5 : 10)
            let y: CGFloat = small ? 10 : 4
            let dark = [.siamese, .ragdoll, .calico, .munchkin].contains(pet)
            move(41, 21); quad(x+2, y-6, x, y+2)
            quad(x-4, 23, 14, 43)
            outline(dark ? ear : fur, 4, mirrored: right)
            move(33, 24); quad(x+8, y+4, x+6, y+10)
            line(19, 34); fill(cat ? pink : 0xdf7858)
            if coat.ears == .tufted {
                move(10, 14); line(7, 1); line(19, 11)
                fill(ink)
            }
        }
    }

    private func markings() {
        func blaze(_ top: CGFloat, width: CGFloat) {
            move(50, top)
            bothHalves { path in
                path(50-width, 45, 34, 56, 6, 61)
                path(9, 75, 20, 88, 50, 88)
            }
            fill(bib)
        }
        func stripes() {
            move(45, 10); line(55, 10); quad(51, 49, 45, 10); fill(patch)
            both { _ in
                move(26, 13); line(38, 12); quad(44, 48, 26, 13); fill(patch)
                move(5, 40); line(22, 48); line(4, 50)
                move(4, 52); line(23, 58); line(6, 64)
                fill(patch)
            }
        }
        switch pet {
        case .longhairedDachshund:
            both { _ in
                move(50, 12); quad(32, 10, 28, 29); quad(38, 19, 50, 12)
                fill(bib)
            }
            blaze(37, width: 5)
        case .corgi, .beagle, .borderCollie, .tuxedo, .frenchie, .norwegian:
            blaze(pet == .tuxedo ? 35 : 6, width: pet == .borderCollie ? 16 : 6)
            if pet == .norwegian { stripes() }
            if pet == .borderCollie {
                oval(28, 32, 6, 4, 0xf3b46b)
                oval(72, 32, 6, 4, 0xf3b46b)
            }
        case .dachshund, .shiba, .husky, .pomeranian, .jindo:
            both { _ in
                if pet == .husky {
                    move(48, 17); quad(42, 34, 14, 24); line(13, 0); line(47, 3)
                    fill(patch)
                    move(50, 58); quad(32, 17, 8, 39); line(5, 82); line(50, 83)
                    fill(bib)
                } else {
                    oval(32, 32, 6.5, 4.2, bib)
                }
            }
            if pet != .dachshund { blaze(47, width: 9) }
        case .pug:
            oval(50, 62, 33, 26, patch)
            both { _ in
                oval(31, 46, 16, 15, patch)
                move(30, 24); quad(40, 18, 50, 23); stroke(0xc38b5e, 3.5)
            }
        case .schnauzer:
            both { _ in
                move(14, 37); quad(27, 15, 45, 33); quad(42, 41, 14, 37); fill(bib)
            }
            move(18, 59); quad(50, 34, 82, 59); line(70, 83); line(30, 83); fill(bib)
        case .dalmatian:
            oval(62, 13, 11, 10, patch); oval(42, 24, 5, 5, patch)
            oval(31, 47, 13, 16, patch); oval(75, 67, 7, 8, patch)
        case .koreanShorthair, .americanShorthair, .scottishFold, .maineCoon, .bengal:
            stripes()
            blaze(pet == .koreanShorthair ? 40 : 52, width: 7)
            if pet == .bengal {
                both { _ in
                    oval(21, 33, 4, 4, patch)
                    oval(28, 37, 3, 3, patch)
                    oval(37, 30, 3.5, 3.5, patch)
                }
            }
        case .siamese:
            oval(50, 52, 34, 26, patch)
            oval(50, 38, 21, 12, patch)
        case .ragdoll, .calico, .munchkin:
            both { right in
                move(50, 7)
                curve(53, 35, 37, 67, 6, 50)
                line(0, 0); line(50, 0)
                fill(pet == .calico && !right ? 0xf59735 : patch)
            }
            if pet == .munchkin { oval(63, 47, 26, 17, fur) }
        case .russianBlue, .british, .bombay:
            move(29, 20); quad(43, 9, 68, 21); quad(50, 31, 29, 20)
            fill(white, opacity: 0.15)
        case .maltese, .bichon, .poodle, .golden, .angora, .persian: break
        }
    }

    private func features(sleepy: Bool, excited: Bool) {
        let short = [.pug, .frenchie, .persian, .british].contains(pet)
        let eyeY: CGFloat = coat.ears == .feathered ? 40 : (short ? 45 : 47)
        let noseY: CGFloat = coat.ears == .feathered ? 61 : (short ? 53 : 58)
        let eyes: CGFloat = cat || short ? 31 : 34
        if mono {
            stencil(sleepy: sleepy, eyeX: eyes)
            return
        }
        if pet == .maltese {
            both { _ in
                move(50, 14); quad(27, -5, 34, 21); quad(39, 24, 50, 14)
                fill(0xf4566c, 3)
            }
            oval(50, 14, 5, 5, 0xfa8396, 2.5)
        }
        if pet == .poodle || pet == .bichon {
            move(28, 25); quad(35, 32, 42, 24); quad(51, 36, 60, 25); quad(68, 31, 71, 23)
            stroke(patch, 3)
        }
        if pet == .schnauzer {
            both { _ in
                move(50, 53); quad(31, 45, 22, 71); line(29, 69); line(29, 79)
                quad(42, 78, 50, 69); fill(bib, 2.5)
            }
        }
        if !cat || [.russianBlue, .british, .bombay, .siamese].contains(pet) {
            oval(50, noseY+6, short ? 22 : 18, 14.5, bib)
        }
        both { right in
            let iris = pet == .angora && right ? 0xf5b93f : coat.iris
            let wide = cat || short || excited
            let r: CGFloat = wide ? (short ? 10 : 9.2) : 7
            let pale = [.pug, .dachshund, .borderCollie, .tuxedo, .bombay, .siamese, .frenchie].contains(pet)
                || (pet == .dalmatian && !right) || (pet == .calico && right)
            if sleepy {
                move(eyes-7, eyeY); quad(eyes, eyeY+8, eyes+7, eyeY)
                stroke(pale ? white : ink, 4)
            } else {
                if pale { oval(eyes, eyeY, r+1.8, r+2.6, white) }
                oval(eyes, eyeY, r, r+1, ink)
                oval(eyes, eyeY+1, r-1.6, r-0.8, iris)
                oval(eyes, eyeY-1, r*0.63, r*0.85, 0x211b28)
                oval(eyes+(right ? 2.1 : -2.1), eyeY-3.7, r*0.31, r*0.31, white)
            }
            if cat {
                move(20, 56); line(4, 53); move(21, 62); line(5, 66)
                stroke(ink, 2.8)
            }
            oval(cat ? 26 : 29, 59, 5.3, 2.8, pink, opacity: 0.68)
        }
        if !sleepy && !cat && ![.dachshund, .schnauzer, .shiba].contains(pet) {
            move(43, noseY+5)
            curve(42, noseY+21, 58, noseY+21, 57, noseY+5)
            fill(0xff8287, 2.8)
        }
        both { _ in
            move(50, noseY+2); quad(47, noseY+10, 40, noseY+6)
            stroke(ink, 3)
        }
        let w: CGFloat = cat ? 6 : 8.5
        move(50, noseY+4.5)
        quad(50-w*1.7, noseY-5, 50, noseY-5)
        quad(50+w*1.7, noseY-5, 50, noseY+4.5)
        fill(cat ? 0xe88886 : ink, 2.5)
        if !cat { oval(48, noseY-2, 2.7, 1.2, white, opacity: 0.58) }
    }
}

extension PetDrawing {
    // A template is an alpha mask. Cut the features out instead of desaturating the portrait.
    private func stencil(sleepy: Bool, eyeX: CGFloat) {
        if cat {
            both { _ in
                move(15, 51); line(3, 48); move(15, 59); line(4, 63)
                stroke(ink, 4.5)
            }
        }
        c.setBlendMode(.clear)
        defer { c.setBlendMode(.normal) }
        both { right in
            switch coat.ears {
            case .bat, .cat, .pointed, .tufted, .small:
                let x: CGFloat = coat.ears == .small ? 21 : 15
                let y: CGFloat = coat.ears == .small ? 17 : 11
                move(x, y); line(x + 12, y+9); line(x+2, y+15)
                fill(ink)
            case .feathered:
                move(27, 22); curve(12, 42, 29, 52, 16, 67)
                stroke(ink, 5.5)
            case .long, .drop, .curls:
                move(26, 24); quad(15, 39, 20, coat.ears == .long ? 64 : 54)
                stroke(ink, 5)
            case .folded, .fold:
                move(12, 33); quad(23, 29, 29, 17); stroke(ink, 5)
            case .cloud:
                move(34, 22); quad(43, 27, 50, 20); stroke(ink, 5)
            }
            if sleepy {
                move(eyeX-7, 44); quad(eyeX, 52, eyeX+7, 44); stroke(ink, 5.5)
            } else {
                oval(eyeX, coat.ears == .feathered ? 39 : 45, cat ? 7 : 6, 7.5, ink)
            }
            switch pet {
            case .dachshund, .shiba, .pomeranian:
                move(28, 31); quad(33, 28, 38, 30); stroke(ink, 4.8)
            case .schnauzer:
                move(25, 34); quad(33, 24, 43, 31); stroke(ink, 6)
                move(36, 58); line(29, 66); stroke(ink, 4.5)
            case .husky:
                move(25, 28); quad(36, 28, 43, 37); stroke(ink, 5)
            case .koreanShorthair, .norwegian, .americanShorthair, .maineCoon:
                move(37, 18); line(42, 28); stroke(ink, 5.5)
                if pet == .americanShorthair || pet == .norwegian {
                    move(13, 40); line(19, 43); move(12, 50); line(18, 52); stroke(ink, 4.5)
                }
            case .bengal:
                oval(28, 29, 4, 3.5, ink); oval(39, 26, 3, 4, ink)
            case .dalmatian, .calico, .munchkin:
                if right { oval(63, 26, 6, 5, ink) }
                if pet == .dalmatian && !right { oval(39, 17, 4, 4, ink) }
            case .maltese:
                move(38, 12); line(51, 19); line(38, 25); fill(ink)
            case .siamese:
                move(27, 35); quad(34, 29, 43, 33); stroke(ink, 4)
            case .bombay:
                move(24, 28); quad(34, 22, 43, 24); stroke(ink, 4)
            case .pug, .frenchie:
                move(33, 28); quad(39, 23, 50, 27); stroke(ink, 4.5)
            default: break
            }
            if !sleepy {
                move(50, 60); quad(46, 69, 39, 64); stroke(ink, 4.5)
            }
        }
        if [.corgi, .beagle, .borderCollie, .ragdoll, .tuxedo].contains(pet) {
            move(50, 18); line(44, 34); quad(50, 31, 56, 34); fill(ink)
        }
        move(41, 54); quad(50, 50, 59, 54); quad(50, 69, 41, 54); fill(ink)
    }
}
