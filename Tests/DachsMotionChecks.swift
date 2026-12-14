import AppKit

// Render the colour and silhouette sheets into the same RGBA layout for pixel checks.
// Cropped images can have a row stride inherited from their parent atlas.
private func checkDrawing(_ image: CGImage, _ label: String) throws -> Data {
    let w = image.width, h = image.height
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: DachsSheet.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = c.data?.assumingMemoryBound(to: UInt8.self) else { throw TestFailure(message: label) }
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(w*y+x)*4+3] }
    let vertical = (0..<h).allSatisfy { alpha(0,$0) < 100 && alpha(w-1,$0) < 100 }
    let horizontal = (0..<w).allSatisfy { alpha($0,0) < 100 && alpha($0,h-1) < 100 }
    let torso = (0..<h).filter { alpha(w/2,$0) > 160 }.count
    try expect(vertical && horizontal && torso >= 10, "Clipping or broken back in \(label)")
    return Data(bytes: pixels, count: w*h*4)
}

// Inspect the actual cels. Contact lasts ten frames per diagonal pair.
// The nearer paw is four pixels lower. The two pairs then trade places.
private func checkTrot(_ frames: [Data], age: DachsAge) throws {
    var lastFront = 0, lastRear = 0
    for (i, frame) in frames.enumerated() {
        func ink(_ x: Int, _ y: Int) -> Bool { frame[(320*y + x)*4+3] > 128 }
        guard let middle = (0..<135).first(where: { ink(160, $0) }),
              let rear = (0..<135).first(where: { ink(194, $0) }) else {
            throw TestFailure(message: "Missing back for \(age) \(i)")
        }
        try expect(abs(middle - rear) < 7, "Keep the back level for \(age) \(i)")
        // Check the seam as well as the interior transitions.
        let next = frames[(i+1) % frames.count]
        var changes = 0
        for p in stride(from: 3, to: frame.count, by: 4) where (frame[p] > 128) != (next[p] > 128) {
            changes += 1
        }
        try expect(changes > 100 && changes < 6200, "Discontinuity or repeated frame for \(age) \(i)")

        let tick = i % 12
        if tick < 10 {
            let a = i < 12 ? 164 : 160, b = i < 12 ? 160 : 164
            guard let frontX = (0..<150).first(where: { ink($0,a) }),
                  let rearX = (150..<320).first(where: { ink($0,b) })
            else { throw TestFailure(message: "Missed paw contact in \(age) \(i)") }
            try expect(rearX-frontX > 90, "Keep the front paws clear of the hind paws")
            if tick > 0 {
                try expect((4...8).contains(frontX-lastFront) && (4...8).contains(rearX-lastRear),
                           "Planted paws travel back at ground speed in \(age) \(i)")
            }
            lastFront = frontX
            lastRear = rearX
        }
    }
}

@MainActor func checkDachsMotion() throws {
    for move in WidgetMovement.allCases {
        let sequence = DachsSequence(move)
        let times = sequence.keys.map(\.time)
        try expect(times.first == 0 && (times.last ?? sequence.duration) < sequence.duration &&
                   zip(times, times.dropFirst()).allSatisfy { $0 < $1 },
                   "No repeated last drawing or duplicate key times in \(move)")
        let indices = sequence.keys.map(\.index)
        guard let sheet = DachsSheet(age: .adult, movement: move, finish: .color) else {
            throw TestFailure(message: "Missing animation sheet")
        }
        let frames = indices.compactMap { sheet.image(at: $0) }
        try expect(frames.count == times.count, "Every animation cue has a drawing")
        let animation = sequence.animation(for: frames)
        let keys = animation.keyTimes?.map(\.doubleValue) ?? []
        try expect(keys == times.map { $0 / sequence.duration } + [1] &&
                   animation.values?.count == keys.count && animation.calculationMode == .discrete,
                   "Hold the last frame until the exact loop boundary")
        if move == .day {
            try expect(Set(indices) == Set(DachsCel.allCases.map(\.rawValue)), "Use every drawing in a day")
        }
        if move == .listen {
            try expect(indices.first == DachsCel.alert.rawValue && indices.contains(DachsCel.blink.rawValue) &&
                       indices.contains(DachsCel.perk.rawValue), "Listening starts on the open-eyed profile")
        }
        if move == .run {
            try expect(sequence.duration == 1 && indices == Array(0..<24), "Run through all 24 drawings in order")
        }
    }
    for age in DachsAge.allCases {
        for movement in [WidgetMovement.day, .run] {
            guard let colors = DachsSheet(age: age, movement: movement, finish: .color),
                  let light = DachsSheet(age: age, movement: movement, finish: .white),
                  let dark = DachsSheet(age: age, movement: movement, finish: .black)
            else { throw TestFailure(message: "Missing \(age) \(movement) sheet") }
            let count = movement == .run ? DachsSequence.strideFrames : DachsCel.allCases.count
            try expect(colors.image(at: -1) == nil && colors.image(at: count) == nil, "Keep crops within the sheet")
            var unique = Set<Data>()
            var masks = [Data]()
            for index in 0..<count {
                let label = "\(age) \(movement) \(index)"
                guard let color = colors.image(at: index), let white = light.image(at: index), let black = dark.image(at: index)
                else { throw TestFailure(message: "Missing \(label)") }
                let drawing = try checkDrawing(color, label)
                let a = try checkDrawing(white, label)
                let b = try checkDrawing(black, label)
                unique.insert(drawing)
                if movement == .run { masks.append(a) }
                try expect(drawing.count == 320*180*4 && a.count == drawing.count && a.count == b.count,
                           "Same frame size for \(label)")
                for pixel in stride(from: 0, to: a.count, by: 4) {
                    let alpha = a[pixel+3]
                    if alpha != b[pixel+3] || a[pixel] != alpha || b[pixel] != 0 || alpha > drawing[pixel+3] {
                        throw TestFailure(message: "Misaligned or tinted silhouette in \(label) at \(pixel/4)")
                    }
                }
            }
            try expect(unique.count == count, "Distinct frames in \(age) \(movement) sheet")
            if movement == .run { try checkTrot(masks, age: age) }
        }
    }
    let run = DachsSequence(.run).keys
    try expect(run.count == DachsStride.frames * 2, "One intermediate drawing per menu pose")
    for step in 0..<DachsStride.frames {
        let time = Double(step) / Double(DachsStride.frames)
        for age in DachsAge.allCases {
            for color in [true, false] {
                let original = DachsRunner.image(age: age, color: color, frame: step)
                let gallery = DachsRunner.image(age: age, color: color, frame: step, pet: .longhairedDachshund)
                let tile = PetArt.image(.longhairedDachshund, pose: .run, color: color, frame: step, age: age)
                try expect(original === gallery && gallery === tile,
                           "Same running Dachs in both menu styles and all growth stages")
            }
        }
        try expect(abs(run[2 * step].time - time) < 0.0001, "Match menu and widget key times")
    }
    let options = WidgetOptions(layout: .track, movement: .run, monochromeDachs: true)
    let restored = try JSONDecoder().decode(WidgetOptions.self, from: JSONEncoder().encode(options))
    try expect(restored == options, "Remember the widget's silhouette setting")
    let menu = DachsRunner.image(age: .adult, color: true, frame: 0)
    try expect(menu === PetArt.image(.longhairedDachshund, pose: .run) &&
               WidgetOptions(layout: .track, pet: .longhairedDachshund).usesDachsMotion &&
               !WidgetOptions(layout: .track, pet: .dachshund).usesDachsMotion,
               "Use the cream Dachs motion in the gallery without changing the short-haired dog")
    try expect(menu === DachsRunner.image(age: .adult, color: true, frame: DachsStride.frames), "Wrap menu frame cache")
}
