import AppKit
import ImageIO

// Artwork has intentionally uneven gutters. Bounds are in source pixels, from the top left.
@MainActor enum PetPortraits {
    private static let sheets: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 2
        return cache
    }()
    /// A decoded sheet is about 6 MB and a baked cell a few KB. Sheets go once the requests that needed them are over.
    private static var release: DispatchWorkItem?
    private static func releaseSoon() {
        release?.cancel()
        let work = DispatchWorkItem { sheets.removeAllObjects() }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    static func image(_ pet: MenuPet, pose: PetPose, size: NSSize) -> NSImage? {
        let badged = pose == .charge || pose == .alert || pose == .sweat
        let sourcePose: PetPose = badged ? .face : pose
        guard let rect = bounds(pet, pose: sourcePose) else { return nil }
        let name = filename(pet, pose: sourcePose)
        let sheet: CGImage
        if let cached = sheets.object(forKey: name as NSString) {
            sheet = cached
        } else {
            guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            sheets.setObject(image, forKey: name as NSString)
            sheet = image
            releaseSoon()
        }
        // Bake just the selected cell at Retina resolution. A subimage alone retains its whole sheet.
        let width = Int(size.width * 2), height = Int(size.height * 2)
        guard let crop = sheet.cropping(to: rect),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let scale = min(size.width / rect.width, size.height / rect.height) * (badged ? 0.82 : 1)
        let w = rect.width * scale, h = rect.height * scale
        context.interpolationQuality = .high
        let offset = badged ? size.width * 0.16 : 0
        context.draw(crop, in: CGRect(x: size.width-w-offset, y: size.height-h-offset*0.7, width: w*2, height: h*2))
        if badged {
            context.translateBy(x: 0, y: size.height*2)
            context.scaleBy(x: size.width/52, y: -size.height/44)
            context.setLineJoin(.round)
            PetDrawing(c: context, pet: pet, coat: pet.coat, mono: false).badge(pose)
        }
        guard let rendered = context.makeImage() else { return nil }
        return NSImage(cgImage: rendered, size: size)
    }

    static func filename(_ pet: MenuPet, pose: PetPose) -> String {
        if pet == .longhairedDachshund { return "Dachs-pets-longhair" }
        return "Dachs-pets-" + (pet.isCat ? "cats" : "dogs") + (pose == .face ? "" : "-" + pose.rawValue)
    }

    static func bounds(_ pet: MenuPet, pose: PetPose) -> CGRect? {
        switch pose {
        case .face: return frames(pet).face
        case .peek: return frames(pet).peek
        case .nap: return frames(pet).nap
        default: return nil
        }
    }

    private static func frames(_ pet: MenuPet) -> (face: CGRect, peek: CGRect, nap: CGRect) {
        switch pet {
        case .longhairedDachshund:
            return (rect(15, 59, 707, 655), rect(742, 60, 1422, 636), rect(1449, 103, 2162, 600))
        case .dachshund:
            return (rect(12, 66, 304, 284), rect(15, 69, 305, 299), rect(10, 80, 308, 294))
        case .corgi:
            return (rect(337, 33, 605, 296), rect(335, 33, 608, 298), rect(322, 29, 598, 292))
        case .golden:
            return (rect(632, 46, 926, 304), rect(633, 47, 927, 296), rect(629, 60, 926, 295))
        case .poodle:
            return (rect(940, 44, 1244, 278), rect(941, 45, 1242, 291), rect(940, 54, 1244, 288))
        case .maltese:
            return (rect(9, 362, 306, 601), rect(9, 362, 308, 605), rect(12, 371, 311, 603))
        case .bichon:
            return (rect(321, 339, 616, 605), rect(323, 340, 612, 604), rect(321, 353, 615, 601))
        case .pomeranian:
            return (rect(631, 338, 933, 620), rect(628, 339, 936, 605), rect(632, 343, 943, 603))
        case .shiba:
            return (rect(958, 338, 1232, 604), rect(957, 339, 1234, 604), rect(960, 344, 1238, 604))
        case .jindo:
            return (rect(30, 642, 283, 928), rect(28, 642, 283, 912), rect(20, 652, 294, 912))
        case .borderCollie:
            return (rect(325, 653, 613, 929), rect(323, 652, 618, 914), rect(325, 666, 617, 913))
        case .husky:
            return (rect(646, 642, 919, 931), rect(648, 641, 919, 916), rect(640, 652, 928, 916))
        case .beagle:
            return (rect(944, 669, 1237, 902), rect(940, 671, 1240, 911), rect(940, 686, 1244, 910))
        case .frenchie:
            return (rect(22, 959, 291, 1232), rect(22, 960, 290, 1222), rect(16, 965, 297, 1225))
        case .pug:
            return (rect(318, 979, 607, 1224), rect(319, 981, 610, 1222), rect(309, 988, 607, 1225))
        case .schnauzer:
            return (rect(643, 960, 924, 1238), rect(646, 961, 923, 1223), rect(629, 970, 915, 1226))
        case .dalmatian:
            return (rect(935, 981, 1244, 1222), rect(935, 986, 1241, 1222), rect(927, 997, 1242, 1226))
        case .koreanShorthair:
            return (rect(25, 33, 297, 305), rect(23, 31, 302, 308), rect(17, 31, 307, 308))
        case .russianBlue:
            return (rect(342, 20, 606, 303), rect(341, 19, 606, 310), rect(333, 22, 601, 308))
        case .ragdoll:
            return (rect(631, 34, 935, 317), rect(631, 32, 940, 312), rect(620, 33, 937, 308))
        case .british:
            return (rect(953, 51, 1240, 303), rect(953, 51, 1240, 306), rect(945, 58, 1239, 307))
        case .persian:
            return (rect(10, 341, 320, 617), rect(6, 338, 325, 608), rect(6, 339, 324, 605))
        case .siamese:
            return (rect(342, 333, 601, 606), rect(342, 330, 605, 610), rect(335, 337, 601, 608))
        case .scottishFold:
            return (rect(639, 353, 931, 596), rect(636, 352, 934, 608), rect(629, 353, 934, 606))
        case .munchkin:
            return (rect(953, 330, 1242, 601), rect(951, 329, 1244, 607), rect(949, 328, 1244, 606))
        case .maineCoon:
            return (rect(9, 629, 310, 941), rect(11, 622, 316, 925), rect(7, 626, 318, 929))
        case .norwegian:
            return (rect(322, 637, 633, 943), rect(323, 636, 633, 924), rect(323, 637, 634, 926))
        case .bengal:
            return (rect(650, 637, 917, 914), rect(649, 638, 923, 923), rect(644, 633, 929, 927))
        case .americanShorthair:
            return (rect(954, 643, 1234, 915), rect(952, 644, 1234, 924), rect(946, 650, 1242, 927))
        case .angora:
            return (rect(25, 950, 307, 1244), rect(18, 945, 317, 1241), rect(15, 941, 315, 1242))
        case .bombay:
            return (rect(338, 954, 614, 1234), rect(337, 951, 616, 1240), rect(327, 950, 620, 1237))
        case .calico:
            return (rect(648, 956, 933, 1234), rect(644, 955, 937, 1239), rect(635, 953, 935, 1238))
        case .tuxedo:
            return (rect(965, 955, 1240, 1233), rect(962, 953, 1243, 1239), rect(951, 957, 1245, 1240))
        }
    }

    private static func rect(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int) -> CGRect {
        CGRect(x: left-3, y: top-3, width: right-left+7, height: bottom-top+7)
    }
}
