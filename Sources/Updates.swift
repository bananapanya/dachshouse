import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Only release.sh links Sparkle, so a source build needs no download and never replaces itself with a published one.
@MainActor final class Updates: NSObject, ObservableObject {
    static let shared = Updates()
    /// The version of a published update this copy has not installed.
    @Published private(set) var available: String?
    #if canImport(Sparkle)
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    func start() {
        controller.startUpdater()
        // Shows a new version in the sidebar on launch instead of after the next daily check. Reads the feed only.
        controller.updater.checkForUpdateInformation()
    }
    func check() { controller.checkForUpdates(nil) }
    #else
    func start() {}
    func check() {}
    #endif
}
#if canImport(Sparkle)
extension Updates: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.available = version }
    }
    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in self.available = nil }
    }
}
#endif
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            #if canImport(Sparkle)
            Button("업데이트 확인…") { Updates.shared.check() }
            #endif
        }
    }
}
