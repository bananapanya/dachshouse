import SwiftUI

// Opt-in because occlusion and miniaturization require a logged-in desktop.
@main @MainActor struct WindowChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 160, height: 80),
                                  styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.ignoresMouseEvents = true
            window.alphaValue = 0.05
            var changes = [Bool]()
            window.contentView = NSHostingView(rootView: WindowVisibility { changes.append($0) })

            func verify(_ visible: Bool, _ action: String) async {
                for _ in 0..<60 {
                    if changes == [visible] { changes.removeAll(); return }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                print("FAIL — visibility after \(action), expected [\(visible)], received \(changes)")
                exit(1)
            }
            window.orderFrontRegardless()
            await verify(true, "show")
            window.miniaturize(nil)
            await verify(false, "minimize")
            window.deminiaturize(nil)
            await verify(true, "restore")
            app.hide(nil)
            await verify(false, "hide")
            app.unhideWithoutActivation()
            await verify(true, "unhide")
            window.orderOut(nil)
            await verify(false, "order out")
            window.orderFrontRegardless()
            await verify(true, "reopen")
            window.close()
            await verify(false, "close")
            print("PASS — window visibility, minimize, restore, hide, reopen and close.")
            await checkPanels()
            await checkRunner()
            await checkDesktop()
            await checkQuitting()
            checkThemes()
            checkWidgetSizes()
            exit(0)
        }
        app.run()
    }

    /// A new theme reaches a view that nothing else updates, in a window on screen and in one that is not.
    private static func checkThemes() {
        func fail(_ text: String) -> Never {
            print("FAIL — theme colors: " + text)
            exit(1)
        }
        let domain = "DachsHouse.ThemeWindowChecks"
        let prefs = UserDefaults(suiteName: domain)!
        prefs.removePersistentDomain(forName: domain)
        let model = HouseModel(preferences: prefs)
        struct Square: View {
            @ObservedObject var model: HouseModel
            let asks: Bool
            var body: some View {
                // The app's windows ask for their mode; widgets and sheets only take the app's.
                let square = Rectangle().fill(Ink.accent).frame(width: 40, height: 40)
                if asks { square.preferredColorScheme(model.scheme) } else { square }
            }
        }
        func open(shown: Bool, asks: Bool) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 40, height: 40), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.alphaValue = 0.05
            window.contentView = NSHostingView(rootView: Square(model: model, asks: asks))
            if shown { window.orderFrontRegardless() }
            window.contentView?.layoutSubtreeIfNeeded()
            return window
        }
        // The bitmap is in the display's color space, so a window is compared with a new one, not with the palette.
        func color(_ window: NSWindow) -> [Int] {
            guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let pixel = bitmap.colorAt(x: 20, y: 20) else { return [] }
            return [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        let windows = [open(shown: true, asks: true), open(shown: false, asks: true),
                       open(shown: true, asks: false), open(shown: false, asks: false)]
        var themes = [HouseTheme.ocean, .rose, .mono, .forest, .iris, .walnut]
        for mode in [AppearanceChoice.dark, .light, .system] {
            model.appearance = mode
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            var before = windows.map(color)
            for theme in themes.prefix(2) {
                model.theme = theme
                for (index, window) in windows.enumerated() {
                    let drawn = color(window)
                    let fresh = open(shown: false, asks: index < 2)
                    defer { fresh.close() }
                    guard !drawn.isEmpty, drawn == color(fresh) else {
                        fail("\(mode) \(theme) window \(index) drew \(drawn), a new window \(color(fresh))")
                    }
                    guard drawn != before[index] else { fail("\(mode) \(theme) window \(index) kept the previous theme's color") }
                    guard window.effectiveAppearance.name == NSApp.effectiveAppearance.name, model.scheme == mode.scheme else {
                        fail("\(mode) window \(index) did not return to its own light or dark mode")
                    }
                    before[index] = drawn
                }
            }
            themes.removeFirst(2)
        }
        prefs.removePersistentDomain(forName: domain)
        windows.forEach { $0.close() }
        print("PASS — a new theme recolors open and hidden windows without rebuilding their views.")
    }

    // Offscreen only. Exercise both the charts and the fallback for Macs without a battery.
    private static func checkWidgetSizes() {
        let now = Date()
        let earlier = now.addingTimeInterval(-5)
        var vm = vm_statistics64()
        vm.internal_page_count = 640_000
        let memory = MemoryReading(date: now, total: 16 << 30, pageSize: 16384, vm: vm, swap: nil, pressure: .normal)
        let data = WidgetData(cpu: .init(user: 0.2, system: 0.07), cpuHistory: [(earlier, 0.6), (now, 0.27)],
                              memory: memory, memoryHistory: [], disk: .init(date: now, total: 1_000_000_000_000, free: 212_000_000_000),
                              diskHistory: [], battery: nil, hasBattery: false, chargeHistory: [], network: TransferHistory(), mood: .calm)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        var count = 0
        for layout in WidgetLayout.allCases {
            for skin in WidgetSkin.allCases {
                for compact in [false, true] {
                    autoreleasepool {
                        let options = WidgetOptions(compact: compact, skin: skin, layout: layout)
                        let face = WidgetFace(style: options, data: data, defaultAge: .adult)
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                            .environment(\.colorScheme, skin.paint.dark ? .dark : .light)
                        let view = NSHostingView(rootView: face)
                        let expected = CGSize(width: options.width, height: options.height)
                        window.setContentSize(expected)
                        window.contentView = view
                        defer { window.contentView = nil }
                        view.layoutSubtreeIfNeeded()
                        guard view.fittingSize == expected, view.bounds.size == expected,
                              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                            print("FAIL — \(layout) \(skin) expected \(expected), received \(view.fittingSize)")
                            exit(1)
                        }
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                        count += 1
                    }
                }
            }
        }
        print("PASS — rendered \(count) widget layout, skin and size combinations.")
    }

    /// A real menu bar item. The layers take over its dog, follow the menu bar and leave nothing behind.
    private static func checkRunner() async {
        func fail(_ text: String) -> Never {
            print("FAIL — running menu bar item: " + text)
            exit(1)
        }
        let runner = MenuRunner.shared, look = MenuRunner.Look(age: .adult, color: false, pet: nil)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { fail("no button") }
        button.title = "35%"
        button.imagePosition = .imageLeading
        let pictures = runner.$frame.sink { button.image = MenuArt.named($0.map(look.picture) ?? look.empty, "CPU 35%") }
        defer {
            runner.run([])
            pictures.cancel()
            NSStatusBar.system.removeStatusItem(item)
        }
        func wait(for done: () -> Bool) async -> Bool {
            for _ in 0..<100 {
                if done() { return true }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return done()
        }
        runner.run([look])
        guard DachsStride.shared.moving.value else {
            print("PASS — the menu bar dog stands still with Reduce Motion or Low Power Mode.")
            return
        }
        guard #available(macOS 27, *) else {
            var frames = Set<Int?>()
            guard await wait(for: { frames.insert(runner.frame); return frames.count > 5 }) else { fail("it stands still") }
            print("PASS — the menu bar item draws its running dog itself.")
            return
        }
        guard await wait(for: { runner.frame == nil }) else { fail("no layers") }
        guard let content = button.window?.contentView, let cell = button.cell as? NSButtonCell else { fail("no window") }
        func shown() -> (drawing: Int, color: NSColor)? {
            let place = content.convert(cell.imageRect(forBounds: button.bounds), from: button)
            return (0..<DachsStride.frames).lazy.compactMap { frame in
                MenuRunner.Trace(of: look.picture(frame), in: content, at: place).map { (frame, $0.color) }
            }.first
        }
        var empty = button.image
        var drawings = Set<Int>()
        guard await wait(for: {
            // Copies that come late make it start over.
            if button.image !== empty { (empty, drawings) = (button.image, []) }
            if let drawing = shown()?.drawing { drawings.insert(drawing) }
            return runner.frame == nil && drawings.count > 5
        }), empty?.accessibilityDescription == "CPU 35%" else {
            fail("\(drawings.count) drawings, own picture \(String(describing: runner.frame))")
        }
        let dog = content.convert(cell.imageRect(forBounds: button.bounds), from: button)
        let click = content.convert(NSPoint(x: dog.midX, y: dog.midY), to: content.superview)
        guard content.hitTest(click)?.isDescendant(of: button) == true else { fail("a click does not reach the item") }
        for (name, white) in [(NSAppearance.Name.vibrantLight, CGFloat(0)), (.vibrantDark, 1)] {
            button.window?.appearance = NSAppearance(named: name)
            guard await wait(for: { runner.frame == nil && shown()?.color.redComponent == white }) else { fail("wrong color for \(name.rawValue)") }
        }
        runner.run([])
        guard runner.frame != nil, content.subviews.allSatisfy({ button.isDescendant(of: $0) }) else { fail("layers left behind") }
        print("PASS — the menu bar dog runs in layers, takes clicks, follows the menu bar's color and leaves nothing behind.")
    }

    private static func checkPanels() async {
        let name = "DachsHouse.WindowChecks"
        let prefs = UserDefaults(suiteName: name)!
        prefs.removePersistentDomain(forName: name) // Left behind if an earlier run stopped halfway.
        defer { prefs.removePersistentDomain(forName: name) }
        let model = HouseModel(preferences: prefs)
        let memory = MemoryMonitor(preferences: prefs)
        let battery = BatteryMonitor(preferences: prefs)
        let network = NetworkMonitor(preferences: prefs)
        let controller = WidgetController()
        let first = model.widgetBoard.add()
        model.widget = WidgetOptions(enabled: true, floating: true, compact: true, skin: .liquid, layout: .dials, effect: .sheen)
        let second = model.widgetBoard.add()
        model.widget = WidgetOptions(enabled: true, floating: true, content: .network, layout: .strip)
        controller.connect(model, memory, battery, network) { _ in }
        defer { withExtendedLifetime(controller) {} }

        func check(_ stage: String, count: Int, live: Bool, transfers: Bool) async {
            for _ in 0..<60 {
                let panels = NSApp.windows.filter { $0 is NSPanel && $0.title == "닥스 위젯" && $0.isVisible }
                if panels.count == count && memory.needsCPU == live && memory.cadence == (live ? 5 : 300) &&
                    !memory.needsProcesses && network.cadence == (transfers ? 5 : nil) &&
                    model.statusDiskVisible == (count > 0) { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            print("FAIL — widget sampling after \(stage), CPU \(memory.cadence), network \(String(describing: network.cadence))")
            exit(1)
        }

        await check("opening two widgets", count: 2, live: true, transfers: true)
        model.widgetBoard[first].design = .vitals
        model.widgetBoard[second].design = .week
        await check("replacing the network strip", count: 2, live: true, transfers: false)
        model.widgetBoard[first].enabled = false
        await check("leaving only a weekly report", count: 1, live: false, transfers: false)
        model.widgetBoard[second].design = .history
        await check("restoring the network chart", count: 1, live: true, transfers: true)
        model.widgetBoard[first].enabled = true
        await check("showing the hidden widget", count: 2, live: true, transfers: true)
        model.widgetBoard.remove(second)
        await check("removing the network widget", count: 1, live: true, transfers: false)
        model.widgetBoard.remove(first)
        await check("removing the last visible widget", count: 0, live: false, transfers: false)
        print("PASS — multiple widget panels, live and weekly layouts, network sampling and return to idle.")
    }

    private static func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<60 {
            if done() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        print("FAIL — \(what)")
        exit(1)
    }

    @MainActor private final class QuitProbe: NSObject, NSApplicationDelegate {
        let house = HouseDelegate()
        var replies = [NSApplication.TerminateReply]()
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            replies.append(house.applicationShouldTerminate(sender))
            return .terminateCancel // The checks go on.
        }
    }
    /// AppKit drops a quit request while a sheet is open, and a notice is open when a move has ended.
    private static func checkQuitting() async {
        let name = "DachsHouse.QuitChecks"
        let prefs = UserDefaults(suiteName: name)!
        prefs.removePersistentDomain(forName: name)
        defer { prefs.removePersistentDomain(forName: name) }
        let model = HouseModel(preferences: prefs)
        model.page = .trash
        model.scanTrash = { _ in .ready([]) }
        let probe = QuitProbe()
        probe.house.model = model
        NSApp.delegate = probe
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 940, height: 590), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0.05
        window.contentView = NSHostingView(rootView: Content(model: model).environmentObject(MemoryMonitor(preferences: prefs))
            .environmentObject(BatteryMonitor(preferences: prefs)).environmentObject(NetworkMonitor(preferences: prefs)))
        window.orderFrontRegardless()

        model.moving = true
        NSApp.terminate(nil)
        await wait("quitting waits for a move") { probe.replies == [.terminateCancel] }
        await wait("a slow move is explained") { window.attachedSheet != nil }
        model.moving = false
        model.notice = Notice(title: "휴지통으로 3개 이동", detail: "")
        await wait("the app quits after the move, though a notice is open") { probe.replies == [.terminateCancel, .terminateNow] }
        model.notice = nil
        await wait("close the notice") { window.attachedSheet == nil }
        model.editingRules = true
        await wait("open the rule editor") { window.attachedSheet != nil }
        NSApp.terminate(nil)
        await wait("unsaved rules keep the app open") { probe.replies.count == 2 && window.attachedSheet != nil }
        window.close()
        print("PASS — quitting after a move, with a notice and with unsaved rules open.")
    }

    /// Where a widget stays, what the pointer reaches under its drag view, hiding the app, and gathered menu values.
    private static func checkDesktop() async {
        let name = "DachsHouse.DesktopChecks"
        let prefs = UserDefaults(suiteName: name)!
        prefs.removePersistentDomain(forName: name)
        defer { prefs.removePersistentDomain(forName: name) }
        let model = HouseModel(preferences: prefs)
        let memory = MemoryMonitor(preferences: prefs), battery = BatteryMonitor(preferences: prefs)
        let network = NetworkMonitor(preferences: prefs)
        let controller = WidgetController()
        controller.connect(model, memory, battery, network) { _ in }
        defer { withExtendedLifetime(controller) {} }

        func panel() -> NSPanel? {
            NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.title == "닥스 위젯" && $0.isVisible }
        }

        for (number, screen) in NSScreen.screens.enumerated() {
            model.widget = WidgetOptions(enabled: true, floating: true, compact: true, layout: .week)
            await wait("open a small widget") { panel()?.frame.width == model.widget.width }
            let area = screen.visibleFrame
            panel()?.setFrameOrigin(NSPoint(x: area.minX, y: area.minY + 40))
            guard let place = panel()?.frame else { continue }
            model.widget.enabled = false
            await wait("close the widget") { panel() == nil }
            model.widget.enabled = true
            await wait("a widget returns to its place on screen \(number + 1), expected \(place)") { panel()?.frame == place }
            model.widget.compact = false
            await wait("a widget grows inside screen \(number + 1)") {
                panel().map { $0.frame.width == model.widget.width && area.contains($0.frame) } == true
            }
        }
        await wait("the pointer reaches the charts under the drag view") {
            panel()?.contentView.map { $0.hitTest(NSPoint(x: 150, y: $0.bounds.height - 75)) === $0 } == true
        }
        model.widget.design = .history
        await wait("measure for a visible widget") { memory.cadence == 5 }
        NSApp.hide(nil)
        try? await Task.sleep(for: .milliseconds(500))
        await wait("a desktop widget stays when the app is hidden") { NSApp.isHidden && panel() != nil && memory.cadence == 5 }
        NSApp.unhideWithoutActivation()
        model.widget.enabled = false
        await wait("return to idle") { memory.cadence == 300 && !model.statusDiskVisible }

        model.dashboardInserted = true
        model.menuOptions.parts = [.network]
        await wait("gathered network value") { network.cadence == 5 && memory.cadence == 300 && !model.statusDiskVisible }
        model.menuOptions.parts = [.disk]
        await wait("gathered disk value") { network.cadence == nil && memory.cadence == 300 && model.statusDiskVisible }
        model.menuOptions.parts = [.cpu]
        await wait("gathered CPU value") { memory.cadence == 15 && !model.statusDiskVisible }
        model.menuOptions.parts = []
        model.menuOptions[.dashboard] = .mood
        await wait("mood icon") { memory.cadence == 15 && model.statusDiskVisible }
        model.dashboardInserted = false
        await wait("no integrated item") { memory.cadence == 300 && !model.statusDiskVisible }
        print("PASS — widget places on \(NSScreen.screens.count) screen(s), pointer, hiding the app and gathered values.")
    }
}
