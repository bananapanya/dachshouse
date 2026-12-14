import AppKit

extension PetDrawing {
    func run(_ t: Double) {
        // Keep the ground and anchor points fixed across all twelve frames.
        let low = pet.isDachshund || pet == .corgi || pet == .munchkin
        let slender = cat || pet == .poodle || pet == .dalmatian
        let hip: CGFloat = pet.isDachshund ? 28 : (coat.tail == .bob ? 23 : 17)
        let chest: CGFloat = -18
        let rise = cos(2*t)
        let back = 23 - 2.3*rise + (low ? 5 : 0)
        let depth: CGFloat = (slender && !low) || (low && mono) ? 17 : 21
        let length: CGFloat = low ? 10 : (slender ? 16 : 14)
        let legWidth: CGFloat = slender && !low ? 6.2 : 7.5

        func leg(front: Bool, far: Bool) {
            let phase = -t + (front ? .pi : 0) + (far ? 1.15 : 0)
            let start = (front ? chest : hip) + (far ? -3 : 1)
            let stride = length * cos(phase)
            let lift = max(0, -sin(phase))
            let ground = 54 - (low ? 5 : 9)*lift - 5*abs(cos(phase))
            let joint = start + stride*0.47 + (front ? 4 : -4)
            let knee = (back+9+ground)*0.5 - 3*lift
            let toe = start+stride
            let paw = far ? patch : fur
            for outer in [true, false] {
                if mono && !outer { continue }
                move(start, back+10)
                quad(start, back+14, joint, knee)
                line(toe, ground); line(toe-3.5, ground)
                stroke(outer ? ink : paw, legWidth + (outer ? 3.6 : 0))
            }
            if !mono && (cat || pet == .corgi || pet == .borderCollie || pet == .poodle) {
                oval(toe-2, ground-0.3, legWidth*0.63, legWidth*0.48, pet == .poodle ? patch : bib)
            }
        }

        leg(front: true, far: true)
        leg(front: false, far: true)
        tail(x: hip+4, y: back+6, wave: sin(t-0.6))
        move(chest-9, back-4)
        curve(chest+2, back+2, hip-12, back-2, hip, back)
        curve(hip+14, back+1, hip+13, back+depth+3, hip, back+depth)
        curve(hip-18, back+depth-4, chest+12, back+depth+6, chest-3, back+depth)
        quad(chest-14, back+depth-4, chest-9, back-4)
        guard let body = c.path else { return }
        fill(fur, 2.2)
        if !mono {
            c.saveGState()
            c.addPath(body); c.clip()
            oval(chest+4, back+depth, 20, 8, bib)
            switch pet {
            case .beagle, .tuxedo, .ragdoll, .munchkin, .calico, .dachshund:
                oval(hip-9, back+1, 16, 12, patch)
                if pet == .calico { oval(hip+2, back+9, 7, 7, 0xf59735) }
            case .bengal, .dalmatian:
                oval(hip-8, back+4, 4, 4, patch)
                oval(hip+3, back+10, 3, 3, patch)
                oval(hip-16, back+10, 2.5, 2.5, patch)
            case .koreanShorthair, .americanShorthair, .maineCoon, .scottishFold, .norwegian:
                for x in [hip-15, hip-7, hip+1] {
                    move(x-3, back-2); line(x, back+10); line(x+3, back-2); fill(patch)
                }
            default: break
            }
            c.restoreGState()
            c.addPath(body); stroke(ink, 2.2)
        }
        leg(front: true, far: false)
        leg(front: false, far: false)

        c.saveGState()
        c.translateBy(x: -29, y: back+3+sin(t)*1.6)
        c.rotate(by: -0.10 + sin(t-0.5)*0.075)
        c.scaleBy(x: 0.43, y: 0.43)
        c.translateBy(x: -50, y: -44)
        head(flap: sin(t-1.1)*7)
        c.restoreGState()
    }

    private func tail(x: CGFloat, y: CGFloat, wave: CGFloat) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: x, y: y)
        c.rotate(by: 0.16*wave)
        let tip = -13 + 3*wave
        switch coat.tail {
        case .feathered:
            move(-2, 0)
            curve(8, -2, 6, tip-6, 15, tip-6)
            quad(13, tip-2, 17, tip+3)
            quad(18, tip+7, 15, tip+10)
            line(17, tip+9)
            quad(15, 6, 0, 8)
            fill(fur, 2)
            move(4, 3); quad(13, -1, 13, tip+1); quad(17, 0, 4, 3)
            fill(bib)
        case .bob:
            oval(5, -2, 6, 6, bib, 2)
        case .plume:
            move(-2, 0)
            curve(12, 3, 8, tip-9, 26, tip-3)
            quad(20, tip, 24, tip+4); line(28, tip+3)
            curve(22, 7, 11, 8, 0, 7)
            fill([.ragdoll, .siamese].contains(pet) ? patch : fur, 2)
            move(6, 3); quad(14, 3, 18, tip+5); quad(19, 4, 6, 3)
            fill(bib)
        case .puff:
            move(0, 4); quad(12, 3, 13, -11); stroke(ink, 7)
            move(0, 4); quad(12, 3, 13, -11); stroke(fur, 3.5)
            oval(15, -12, 8, 8, fur, 2)
            oval(13, -15, 3, 2, bib)
        case .curl:
            move(0, 4)
            curve(21, 5, 20, -22, 4, -16)
            curve(-4, -12, 3, -4, 8, -9)
            quad(11, -4, 0, -3)
            fill(fur, 2)
        case .long, .slim:
            let long = coat.tail == .long
            for outer in [true, false] {
                move(0, 3)
                if long {
                    curve(19, 6, 10, tip-8, 26, tip)
                } else {
                    quad(10, 3, 15, tip)
                }
                stroke(outer ? ink : (pet == .siamese ? patch : fur), (long ? 5 : 3) + (outer ? 3.2 : 0))
            }
        }
    }
}
