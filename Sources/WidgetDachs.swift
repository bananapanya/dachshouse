import SwiftUI
import Combine

extension DachsSequence {
    func animation(for frames: [CGImage]) -> CAKeyframeAnimation {
        precondition(frames.count == keys.count)
        let action = CAKeyframeAnimation(keyPath: "contents")
        // Discrete playback holds each drawing until the next key.
        // Close the last interval at 1 so the final paw lift is visible.
        action.values = frames + [frames[0]]
        action.keyTimes = keys.map { NSNumber(value: $0.time / duration) } + [1]
        action.duration = duration
        action.calculationMode = .discrete
        action.repeatCount = .infinity
        return action
    }
}

// A clip lives only while a visible surface is using it. The actor serializes decoding
// and lets multiple widgets and the settings preview reuse the same backing images.
private actor DachsClips {
    static let shared = DachsClips()
    struct Key: Hashable {
        let age: DachsAge
        let movement: WidgetMovement
        let finish: DachsFinish
    }
    final class Clip: Sendable {
        let frames: [CGImage]

        init(frames: [CGImage]) {
            self.frames = frames
        }
    }

    private struct Reference { weak var clip: Clip? }
    private var loaded = [Key: Reference]()

    func clip(_ key: Key, sheet: DachsSheet, sequence: DachsSequence, poster: CGImage) -> Clip? {
        if let clip = loaded[key]?.clip { return clip }
        var frames = [CGImage]()
        // Repeated holds and blinks reuse the same CGImage.
        var cells = [sequence.keys[0].index: poster]
        for (_, index) in sequence.keys {
            guard !Task.isCancelled, let frame = cells[index] ?? sheet.image(at: index) else { return nil }
            cells[index] = frame
            frames.append(frame)
        }
        let clip = Clip(frames: frames)
        loaded[key] = Reference(clip: clip)
        return clip
    }
}

// Core Animation advances only the illustration. Updating unrelated statistics must
// not restart playback or invalidate the parent SwiftUI view at the animation rate.
private struct DachsPlayer: NSViewRepresentable {
    let key: DachsClips.Key
    let active: Bool

    final class Stage: NSView {
        private var key: DachsClips.Key?
        private var playing = false
        private var preparation: Task<Void, Never>?
        private var clip: DachsClips.Clip?
        private var observer: AnyCancellable?
        private let token = UUID()
        private let picture = CALayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            picture.contentsGravity = .resizeAspect
            picture.frame = bounds
            picture.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(picture)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(_ next: DachsClips.Key, active: Bool) {
            guard next != key || active != playing else { return }
            stop()
            // Pausing keeps the poster already on screen; decoding the sheet again costs several milliseconds.
            if next == key && !active { return }
            key = next
            let sequence = DachsSequence(next.movement)
            let sheet = DachsSheet(age: next.age, movement: next.movement, finish: next.finish)
            let poster = sheet?.image(at: sequence.keys[0].index)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = poster
            CATransaction.commit()
            guard active, let sheet, let poster else { return }
            playing = true
            preparation = Task(priority: .userInitiated) { [weak self] in
                guard let clip = await DachsClips.shared.clip(next, sheet: sheet, sequence: sequence, poster: poster),
                      !Task.isCancelled, let self else { return }
                self.clip = clip
                picture.add(sequence.animation(for: clip.frames), forKey: "motion")
                if next.movement == .run { followCPU() }
            }
        }

        private func followCPU() {
            DachsStride.shared.display(token, visible: true, player: true)
            observer = DachsStride.shared.speed.removeDuplicates().sink { [weak self] fps in
                self?.setTempo(fps)
            }
        }

        private func setTempo(_ fps: Int) {
            let now = CACurrentMediaTime()
            let local = picture.convertTime(now, from: nil)
            let parent = picture.superlayer?.convertTime(now, from: nil) ?? now
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.beginTime = parent
            picture.timeOffset = local
            picture.speed = DachsStride.cyclesPerSecond(fps)
            CATransaction.commit()
        }

        func stop() {
            preparation?.cancel()
            preparation = nil
            if observer != nil { DachsStride.shared.display(token, visible: false) }
            observer = nil
            picture.removeAnimation(forKey: "motion")
            picture.speed = 1
            picture.beginTime = 0
            picture.timeOffset = 0
            clip = nil
            playing = false
        }
    }

    func makeNSView(context: Context) -> Stage { Stage(frame: .zero) }
    func updateNSView(_ view: Stage, context: Context) { view.configure(key, active: active) }
    static func dismantleNSView(_ view: Stage, coordinator: ()) { view.stop() }
}

struct WidgetDachs: View {
    let age: DachsAge
    let movement: WidgetMovement
    var finish = DachsFinish.color
    @Environment(\.accessibilityReduceMotion) private var reduce
    @HouseState private var visible = false
    @HouseState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @HouseState private var asleep = false

    var body: some View {
        DachsPlayer(key: .init(age: age, movement: movement, finish: finish),
                    active: visible && !reduce && !lowPower && !asleep)
            .aspectRatio(16/9, contentMode: .fit)
            .background(WindowVisibility { visible = $0 })
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in asleep = true }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in asleep = false }
            .accessibilityLabel(age.title + " · " + movement.title)
    }
}
