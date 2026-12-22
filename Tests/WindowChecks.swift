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
            checkWidgetSizes()
            exit(0)
        }
        app.run()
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
}
