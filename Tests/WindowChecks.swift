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
            exit(0)
        }
        app.run()
    }
}
