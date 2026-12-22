import AppKit
import ImageIO

@MainActor func checkPets() throws {
    let domain = "DachsHouse.PetChecks"
    let prefs = UserDefaults(suiteName: domain)!
    prefs.removePersistentDomain(forName: domain) // Left behind if an earlier run stopped halfway.
    defer { prefs.removePersistentDomain(forName: domain) }
    let model = HouseModel(preferences: prefs)
    var options = MenuOptions(settings: ["dashboard": "mood", "age": "senior", "cpu": "runner",
                                         "disk": "face", "diskPet": "dachshund"])
    try expect(options.pet(for: .dashboard) == nil && options.pet(for: .cpu) == nil && options.age == .senior,
               "Legacy choices keep their original Dachs artwork")
    options.select(.corgi, for: .dashboard)
    options.select(.poodle, for: .cpu)
    options.select(.longhairedDachshund, for: .network)
    options[.memory] = .none
    options.select(.ragdoll, for: .memory)
    options.setPetColor(true, for: .cpu)
    options.setPetColor(false, for: .memory)
    model.menuOptions = options
    model.widget.pet = .longhairedDachshund
    model.widget.petPose = .nap
    let restored = HouseModel(preferences: prefs)
    let saved = restored.menuOptions
    try expect(saved[.dashboard] == .mood && saved.pet(for: .dashboard) == .corgi &&
               saved[.cpu] == .sprint && saved.pet(for: .cpu) == .poodle &&
               saved[.memory] == .face && saved.pet(for: .memory) == .ragdoll && !saved.petInColor(.memory) &&
               restored.widget.pet == .longhairedDachshund && restored.widget.petPose == .nap,
               "Independent menu and widget pets, poses and colors survive relaunch")
    try expect(saved.pet(for: .disk) == .dachshund && saved.pet(for: .network) == .longhairedDachshund,
               "The old dachshund ID stays short-haired alongside the long-haired choice")
    options[.memory] = .standard
    try expect(options.pet(for: .memory) == nil, "System symbols ignore the saved pet")
    options[.memory] = .nap
    try expect(options.pet(for: .memory) == .ragdoll, "Changing expressions preserves the cat")
    options[.dashboard] = .dachs
    options[.dashboard] = .mood
    try expect(options.pet(for: .dashboard) == nil && options.age == .senior, "Return to the original Dachs")
    try expect(Set(DachsMood.allCases.map(\.petPose)).count == DachsMood.allCases.count, "Distinct status expressions")

    let pets = MenuPet.allCases
    try expect(pets.filter(\.isCat).count >= 16 && pets.filter { !$0.isCat }.count >= 17 &&
               Set(pets.map(\.name)).count == pets.count, "Full gallery with unique names")
    for pose in [PetPose.face, .peek, .nap, .run] {
        let long = PetArt.image(.longhairedDachshund, pose: pose, color: false)
        let short = PetArt.image(.dachshund, pose: pose, color: false)
        try expect(long.tiffRepresentation != short.tiffRepresentation, "Distinct dachshund masks for \(pose)")
    }
    var dimensions = [String: CGRect]()
    var frames = [String: [CGRect]]()
    for pet in pets {
        for pose in [PetPose.face, .peek, .nap] {
            let name = PetPortraits.filename(pet, pose: pose)
            if dimensions[name] == nil {
                let url = URL(fileURLWithPath: "Resources").appendingPathComponent(name + ".png")
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw TestFailure(message: "Missing pet sheet " + name)
                }
                dimensions[name] = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
            }
            guard let rect = PetPortraits.bounds(pet, pose: pose) else { throw TestFailure(message: "Missing portrait") }
            try expect(dimensions[name]?.contains(rect) == true && rect.width > 200 && rect.height > 200 &&
                       !frames[name, default: []].contains(rect), "Unique full portrait for \(pet) / \(pose)")
            frames[name, default: []].append(rect)
        }
        for color in [true, false] {
            for pose in PetPose.allCases {
                let icon = PetArt.image(pet, pose: pose, color: color)
                let size = pose == .run ? NSSize(width: 32, height: 18) : NSSize(width: 24, height: 20)
                try expect(icon.isTemplate == !color && icon.size == size, "Size and tint for \(pet) / \(pose)")
            }
            try checkStride(pet, color: color)
            let run = DachsRunner.image(age: .adult, color: color, frame: 0, pet: pet)
            try expect(run === PetArt.image(pet, pose: .run, color: color, frame: DachsStride.frames) &&
                       run !== PetArt.image(pet, pose: .run, color: color, frame: 1),
                       "Reuse the same sprite after one stride")
        }
    }
}

// Inspect the edge pixels at 4× to catch ear tips or tails clipped during a stride.
@MainActor private func checkStride(_ pet: MenuPet, color: Bool) throws {
    let width = 128, height = 72
    var frames = Set<Data>()
    for frame in 0..<DachsStride.frames {
        try autoreleasepool {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap), let pixels = bitmap.bitmapData
            else { throw TestFailure(message: "Cannot render pet frame") }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            let icon = PetArt.image(pet, pose: .run, color: color, frame: frame)
            icon.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
            let row = bitmap.bytesPerRow
            func clear(_ x: Int, _ y: Int) -> Bool { pixels[y*row+x*4+3] <= 128 }
            let topBottom = (0..<width).allSatisfy { clear($0, 0) && clear($0, height-1) }
            let sides = (0..<height).allSatisfy { clear(0, $0) && clear(width-1, $0) }
            try expect(topBottom && sides, "Clipped \(pet) on frame \(frame)")
            if !color && pet == .longhairedDachshund {
                // The eye is a closed cutout in the muzzle. Test the actual
                // template at menu size throughout the bob of the head.
                var eye = false
                for y in 19...31 {
                    for x in 16...21 where clear(x,y) && clear(x,y+1) {
                        if !clear(x-4,y) && !clear(x+4,y) && !clear(x,y-4) && !clear(x,y+4) { eye = true }
                    }
                }
                try expect(eye, "Visible eye on the long-haired Dachs profile in frame \(frame)")
            }
            frames.insert(Data(bytes: pixels, count: row * height))
        }
    }
    try expect(frames.count == DachsStride.frames, "Distinct running frames for \(pet)")
}
