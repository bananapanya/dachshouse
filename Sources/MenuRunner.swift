import AppKit
import Combine

/// Runs the dog in the menu bar without redrawing its item.
///
/// macOS keeps several copies of an item for every menu bar, and AppKit redraws all of them, seen or not, whenever the item
/// changes. At twelve drawings a second that took a quarter of a core. So the item only keeps an empty picture with its name,
/// and a layer over the item and over each copy shows the drawings.
///
/// The copies are not documented. Their place and color are read from the dog that macOS drew there, and if one of them does
/// not show it, the item keeps changing its own picture.
@MainActor final class MenuRunner: ObservableObject {
    static let shared = MenuRunner()

    struct Look: Hashable {
        let age: DachsAge
        let color: Bool
        let pet: MenuPet?

        @MainActor func picture(_ frame: Int) -> NSImage {
            DachsRunner.image(age: age, color: color, frame: frame, pet: pet)
        }

        /// As large as the dog. It stays a template, because an inactive menu bar dims the value next to one differently.
        @MainActor var empty: NSImage {
            let image = NSImage(size: picture(0).size, flipped: false) { _ in true }
            image.isTemplate = !color
            return image
        }
    }

    /// The drawing that the items show themselves. Nil while they are empty and the layers run.
    @Published private(set) var frame: Int? = 0

    private let clock = DachsStride.shared
    private let key = UUID()
    private var looks = [Look]()
    private var covers = [RunnerCover]()
    private var covered = Set<ObjectIdentifier>()
    private var nextCheck: TimeInterval = 0
    private var wait = 0.1
    /// When to see whether the layers really took the place of the items' own pictures.
    private var review: TimeInterval?
    private var failures = 0
    private var observers = Set<AnyCancellable>()

    private init() {
        clock.moving.sink { [weak self] _ in self?.restart() }.store(in: &observers)
        // Sent before the change, while every copy still shows the last drawing.
        clock.$frame.sink { [weak self] next in self?.advance(to: next) }.store(in: &observers)
    }

    /// One look for every item with a running dog.
    func run(_ looks: [Look]) {
        self.looks = looks
        clock.display(key, visible: !looks.isEmpty)
        restart()
    }

    private func restart() {
        failures = 0
        wait = 0.1
        uncover()
    }

    private func advance(to next: Int) {
        guard !looks.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextCheck {
            nextCheck = now + 1
            if covers.isEmpty {
                cover(now)
            } else if Set(windows.map(ObjectIdentifier.init)) != covered || !covers.allSatisfy(\.fits) {
                // Another display or full screen space brings new copies, and another desktop picture new colors.
                uncover()
            }
        }
        if let due = review, now >= due {
            review = nil
            if covers.allSatisfy(\.isAlone) {
                failures = 0
            } else {
                failures += 1
                uncover()
            }
        }
        covers.forEach { $0.show(next) }
        let own = covers.isEmpty ? next : nil
        if frame != own { frame = own }
    }

    /// The macOS versions whose menu bar was seen to show the layers. The review below cannot tell whether they reach the
    /// screen, so an older menu bar and one that nobody has looked at yet both have the items draw themselves.
    static let seen = 27...27

    static func layers(on system: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> Bool { seen.contains(system) }

    private func cover(_ now: TimeInterval) {
        guard Self.layers(), failures < 3 else { return }
        guard let places = places() else {
            // Copies come late at login or with a new display. Look again, but less and less often.
            nextCheck = now + wait
            wait = min(60, wait * 2)
            return
        }
        for (ink, places) in Dictionary(grouping: places, by: \.ink) {
            let drawings = (0..<DachsStride.frames).map { ink.drawing($0) }
            covers += places.map { place in
                RunnerCover(place, drawings: drawings) { [weak self] in self?.nextCheck = 0 }
            }
        }
        covered = Set(windows.map(ObjectIdentifier.init))
        wait = 0.1
        review = now + 0.3
    }

    private func uncover() {
        covers.forEach { $0.removeFromSuperview() }
        covers = []
        review = nil
        nextCheck = 0
        if frame != clock.frame { frame = clock.frame }
    }

    // MARK: The items and their copies

    fileprivate struct Ink: Hashable {
        let look: Look
        /// What macOS made of a template. Nil for a dog in its own colors.
        let color: NSColor?
        let scale: CGFloat

        @MainActor func drawing(_ frame: Int) -> CGImage? {
            let picture = look.picture(frame)
            return MenuRunner.bitmap(Int(picture.size.width * scale), Int(picture.size.height * scale)) { context, rect in
                picture.draw(in: rect)
                guard let color else { return }
                context.setBlendMode(.sourceIn)
                context.setFillColor(color.cgColor)
                context.fill(rect)
            }?.makeImage()
        }
    }

    @MainActor fileprivate struct Place {
        let view: NSView
        let rect: NSRect
        let look: Look
        let trace: Trace
        var ink: Ink { Ink(look: look, color: look.color ? nil : trace.color, scale: view.window?.backingScaleFactor ?? 2) }
    }

    /// The windows of the items in the menu bar and of their copies, which all have the same private class.
    private var windows: [NSWindow] {
        let windows = NSApplication.shared.windows.filter { $0.level == .statusBar }
        guard let sample = windows.first(where: { Self.button(in: $0) != nil }) else { return [] }
        return windows.filter { window in
            guard type(of: window) == type(of: sample) else { return false }
            // An item that is switched off keeps its windows, with the last drawing in them.
            guard window.responds(to: NSSelectorFromString("statusItem")),
                  let item = window.value(forKey: "statusItem") as? NSStatusItem else { return true }
            return item.isVisible
        }
    }

    /// Where the running items and all their copies show the last drawing. Nil if one of them does not.
    private func places() -> [Place]? {
        let windows = windows, buttons = windows.compactMap(Self.button)
        guard !buttons.isEmpty, windows.count.isMultiple(of: buttons.count) else { return nil }
        // Two running dogs can have nearly the same shape, so the best match counts.
        func best(_ places: [Place]) -> Place? { places.max { $0.trace.match < $1.trace.match } }
        func place(_ look: Look, in view: NSView, at rect: NSRect) -> Place? {
            Trace(of: look.picture(clock.frame), in: view, at: rect).map { Place(view: view, rect: rect, look: look, trace: $0) }
        }
        let items = buttons.compactMap { button in
            Self.picture(in: button).flatMap { rect in best(Set(looks).compactMap { place($0, in: button, at: rect) }) }
        }
        let copies = windows.filter { Self.button(in: $0) == nil }.compactMap { window in
            best(items.compactMap { item in
                guard let view = window.contentView.flatMap({ Self.view(of: item.view.bounds.size, in: $0) }) else { return nil }
                var rect = item.rect
                if view.isFlipped != item.view.isFlipped { rect.origin.y = view.bounds.height - rect.maxY }
                return place(item.look, in: view, at: rect)
            })
        }
        let each = windows.count / buttons.count
        return items.count == looks.count && copies.count == looks.count * (each - 1) ? items + copies : nil
    }

    private static func button(in window: NSWindow) -> NSStatusBarButton? {
        func search(_ view: NSView) -> NSStatusBarButton? {
            (view as? NSStatusBarButton) ?? view.subviews.lazy.compactMap(search).first
        }
        return window.contentView.flatMap(search)
    }

    fileprivate static func picture(in button: NSStatusBarButton) -> NSRect? {
        (button.cell as? NSButtonCell)?.imageRect(forBounds: button.bounds)
    }

    /// The topmost view with the size of the item's button.
    private static func view(of size: NSSize, in view: NSView) -> NSView? {
        for child in view.subviews.reversed() {
            if let match = self.view(of: size, in: child) { return match }
        }
        return view.bounds.size == size ? view : nil
    }

    fileprivate static func bitmap(_ width: Int, _ height: Int, draw: (CGContext, NSRect) -> Void) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(context, NSRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// How a picture came out in a menu bar. Nil unless it is there, in the right place and with nothing else.
    @MainActor struct Trace {
        let match: Double
        let opacity: Double
        /// Of the most opaque pixel.
        let color: NSColor

        init?(of picture: NSImage, in view: NSView, at rect: NSRect) {
            guard let shown = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
            view.cacheDisplay(in: rect, to: shown)
            self.init(of: picture, in: shown)
        }

        init?(of picture: NSImage, in shown: NSBitmapImageRep) {
            let count = shown.pixelsWide * shown.pixelsHigh * 4
            func pixels(_ draw: (NSRect) -> Void) -> [Double]? {
                let context = MenuRunner.bitmap(shown.pixelsWide, shown.pixelsHigh) { draw($1) }
                guard let data = context?.data else { return nil }
                return withExtendedLifetime(context) { UnsafeRawBufferPointer(start: data, count: count).map { Double($0) } }
            }
            guard let seen = pixels({ shown.draw(in: $0) }), let drawn = pixels({ picture.draw(in: $0) }) else { return nil }
            func top(_ pixels: [Double]) -> Int { stride(from: 0, to: count, by: 4).max { pixels[$0 + 3] < pixels[$1 + 3] } ?? 0 }
            let ink = top(seen), alpha = seen[ink + 3]
            guard alpha > 0 else { return nil }
            let tint = (0..<3).map { seen[ink + $0] / alpha }
            var both = 0.0, seenSquares = 0.0, drawnSquares = 0.0
            for i in 0..<count {
                let channel = i % 4
                // macOS fills the shape of a template with one color.
                let wanted = picture.isTemplate && channel < 3 ? drawn[i - channel + 3] * tint[channel] : drawn[i]
                both += seen[i] * wanted
                seenSquares += seen[i] * seen[i]
                drawnSquares += wanted * wanted
            }
            match = both / (seenSquares * drawnSquares).squareRoot()
            // The same drawing scores 0.994 or more, the next one at most 0.982 and one that is a point off 0.94.
            guard match > 0.99 else { return nil }
            opacity = min(1, alpha / drawn[top(drawn) + 3])
            // Rounded, because white can come out as 254 in one copy and 255 in another.
            let steps = tint.map { ($0 * 51).rounded() / 51 }
            color = NSColor(srgbRed: steps[0], green: steps[1], blue: steps[2], alpha: 1)
        }
    }
}

/// Shows the drawings over an item or one of its copies.
private final class RunnerCover: NSView {
    private let dog = CALayer()
    private let look: MenuRunner.Look
    private let drawings: [CGImage?]
    private weak var button: NSStatusBarButton?
    private let tone: NSAppearance.Name
    private let scale: CGFloat
    private let changed: () -> Void
    private var shown = 0

    init(_ place: MenuRunner.Place, drawings: [CGImage?], changed: @escaping () -> Void) {
        look = place.look
        scale = place.ink.scale
        self.drawings = drawings
        self.changed = changed
        button = place.view as? NSStatusBarButton
        // AppKit makes the copies from the view around the button, so the item's own layer goes above that.
        let host = button?.window?.contentView ?? place.view
        tone = host.effectiveAppearance.name
        super.init(frame: host.convert(place.rect, from: place.view))
        wantsLayer = true
        // The value next to the dog can become wider or narrower.
        autoresizingMask = [.maxXMargin, .minYMargin, .maxYMargin]
        dog.frame = bounds
        dog.opacity = Float(place.trace.opacity)
        dog.actions = ["contents": NSNull()]
        layer?.addSublayer(dog)
        host.addSubview(self)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// AppKit also switches the item's appearance for a moment to draw each copy, so `fits` compares it later.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changed()
    }

    /// The item moves to the display in use.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        changed()
    }

    /// Even without a visible window: the copy in the menu bar of a display that is not in use counts as covered.
    func show(_ frame: Int) {
        shown = frame
        dog.contents = drawings[frame]
    }

    var fits: Bool {
        guard let superview, window?.backingScaleFactor == scale, effectiveAppearance.name == tone else { return false }
        guard let button else { return true }
        guard let place = MenuRunner.picture(in: button).map({ superview.convert($0, from: button) }) else { return false }
        return abs(place.minX - frame.minX) < 0.5 && abs(place.minY - frame.minY) < 0.5
    }

    /// The item below is empty, and the layer shows the dog as macOS did.
    var isAlone: Bool { superview.flatMap { MenuRunner.Trace(of: look.picture(shown), in: $0, at: frame) } != nil }
}
