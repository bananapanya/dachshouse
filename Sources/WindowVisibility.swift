import SwiftUI

// A SwiftUI view can remain mounted while its window is minimized, covered, or hidden.
struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Observer: NSView {
        var changed: ((Bool) -> Void)?
        private var visible = false
        private var scheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                             NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
                             NSWindow.didBecomeKeyNotification] {
                    center.addObserver(self, selector: #selector(check), name: name, object: window)
                }
                for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                    center.addObserver(self, selector: #selector(check), name: name, object: nil)
                }
            }
            check()
        }

        @objc private func check() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                let showing = self.window.map {
                    $0.isVisible && !$0.isMiniaturized && !(NSApp.isHidden && $0.canHide) && $0.occlusionState.contains(.visible)
                } ?? false
                guard showing != self.visible else { return }
                self.visible = showing
                self.changed?(showing)
            }
        }
    }

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.changed = changed
        return view
    }
    func updateNSView(_ view: Observer, context: Context) { view.changed = changed }
}
