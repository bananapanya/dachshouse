import SwiftUI
import Combine

// All visible runners share one stride and one aggregate CPU reading. No process sampling.
@MainActor final class DachsStride: ObservableObject {
    static let shared = DachsStride()
    static let frames = DachsSequence.strideFrames / 2
    private static let minimumFPS = frames
    private static let maximumFPS = frames * 2
    @Published private(set) var frame = 0
    // Layer-backed views only need speed updates. Menu items still use the frame clock.
    let speed = CurrentValueSubject<Int, Never>(DachsStride.minimumFPS)
    /// False with Reduce Motion or Low Power Mode and while nobody can see the screen.
    let moving = CurrentValueSubject<Bool, Never>(false)
    private var players = Set<UUID>()
    private var timer: Timer?
    private var interval: TimeInterval?
    private var ticks: CPUTicks?
    private var nextSample: TimeInterval = 0
    private var asleep = false
    private var switchedOut = false // Another account is using the screen.
    private var surfaces = Set<UUID>()
    private var observers = Set<AnyCancellable>()

    static func fps(_ busy: Double?) -> Int {
        guard let busy, busy.isFinite else { return minimumFPS }
        return minimumFPS + Int((Double(maximumFPS - minimumFPS) * min(1, max(0, busy))).rounded())
    }

    // Larger drawings have twice as many poses, but share the menu's stride duration.
    static func cyclesPerSecond(_ fps: Int) -> Float { Float(fps) / Float(frames) }

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            center.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] note in
                switch name {
                case NSWorkspace.screensDidSleepNotification: self?.asleep = true
                case NSWorkspace.screensDidWakeNotification: self?.asleep = false
                case NSWorkspace.sessionDidResignActiveNotification: self?.switchedOut = true
                case NSWorkspace.sessionDidBecomeActiveNotification: self?.switchedOut = false
                default: break
                }
                self?.update()
            }.store(in: &observers)
        }
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.update() }.store(in: &observers)
    }

    func display(_ key: UUID, visible: Bool, player: Bool = false) {
        if visible {
            surfaces.insert(key)
            if player { players.insert(key) }
        } else {
            surfaces.remove(key)
            players.remove(key)
        }
        update()
    }

    private func update() {
        if surfaces.isEmpty || asleep || switchedOut || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ||
            ProcessInfo.processInfo.isLowPowerModeEnabled {
            timer?.invalidate()
            timer = nil
            interval = nil
            ticks = nil
            if frame != 0 { frame = 0 }
            if moving.value { moving.send(false) }
            return
        }
        if timer == nil {
            ticks = CPUTicks.read()
            nextSample = ProcessInfo.processInfo.systemUptime + 2
            speed.send(Self.fps(nil))
        }
        schedule(speed.value)
        if !moving.value { moving.send(true) }
    }

    private func schedule(_ fps: Int) {
        let step: TimeInterval = surfaces == players ? 2 : 1 / Double(fps)
        guard interval != step else { return }
        interval = step
        timer?.invalidate()
        let timer = Timer(timeInterval: step, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        timer.tolerance = timer.timeInterval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func advance() {
        if surfaces != players { frame = (frame + 1) % Self.frames }
        let now = ProcessInfo.processInfo.systemUptime
        if surfaces == players || now >= nextSample {
            let sample = CPUTicks.read()
            let speed = Self.fps(ticks.flatMap { sample?.load(since: $0)?.busy })
            nextSample = now + 2
            ticks = sample
            if speed != self.speed.value {
                self.speed.send(speed)
                schedule(speed)
            }
        }
    }
}

// Exact status item size, independent of the pose. The larger variant is for cards and headers.
@MainActor enum DachsRunner {
    private struct Key: Hashable {
        let age: DachsAge
        let color: Bool
        let large: Bool
        let frame: Int
    }
    private static var images = [Key: NSImage]()

    static func image(age: DachsAge, color: Bool, large: Bool = false, frame: Int, pet: MenuPet? = nil) -> NSImage {
        if let pet, pet != .longhairedDachshund {
            return PetArt.image(pet, pose: .run, color: color, large: large, frame: frame)
        }
        let step = ((frame % DachsStride.frames) + DachsStride.frames) % DachsStride.frames
        let key = Key(age: age, color: color, large: large, frame: step)
        if let image = images[key] { return image }
        let size = large ? NSSize(width: 160, height: 90) : NSSize(width: 32, height: 18)
        guard let sheet = DachsSheet(age: age, movement: .run, finish: color ? .color : .black) else {
            return NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: age.title) ?? NSImage(size: size)
        }
        // Read the sheet once for a running menu item. Gallery cards generally
        // show a single large still, so only decode the requested drawing there.
        let steps = large ? step..<(step+1) : 0..<DachsStride.frames
        for i in steps {
            guard let frame = sheet.image(at: i * 2, width: large ? 320 : 64) else { continue }
            let image = NSImage(cgImage: frame, size: size)
            image.isTemplate = !color
            images[Key(age: age, color: color, large: large, frame: i)] = image
        }
        return images[key] ?? NSImage(size: size)
    }
}

struct RunningDachs: View {
    let age: DachsAge
    var color = true
    var pet: MenuPet?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @HouseState private var key = UUID()
    @HouseState private var visible = false
    var body: some View {
        if pet == nil || pet == .longhairedDachshund {
            WidgetDachs(age: age, movement: .run, finish: color ? .color : (scheme == .dark ? .white : .black))
        } else {
            petRunner
        }
    }

    private var petRunner: some View {
        Group {
            if visible && !reduceMotion {
                RunnerFrame(age: age, color: color, pet: pet)
            } else {
                Image(nsImage: DachsRunner.image(age: age, color: color, large: true, frame: 0, pet: pet))
                    .resizable().scaledToFit()
            }
        }
        .background(WindowVisibility { visible = $0 })
        .onChange(of: visible && !reduceMotion) { _, play in DachsStride.shared.display(key, visible: play) }
        .onDisappear { DachsStride.shared.display(key, visible: false); visible = false }
        .accessibilityLabel("CPU 사용률에 맞춰 달리는 " + (pet?.name ?? "닥스"))
    }

    private struct RunnerFrame: View {
        let age: DachsAge
        let color: Bool
        let pet: MenuPet?
        @ObservedObject private var clock = DachsStride.shared
        var body: some View {
            Image(nsImage: DachsRunner.image(age: age, color: color, large: true, frame: clock.frame, pet: pet))
                .resizable().scaledToFit()
        }
    }
}
