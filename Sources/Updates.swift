import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Only release.sh links Sparkle, so a source build needs no download and never replaces itself with a published one.
@MainActor enum Updates {
    #if canImport(Sparkle)
    private static let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    static func start() { _ = controller }
    static func check() { controller.checkForUpdates(nil) }
    #else
    static func start() {}
    #endif
}
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            #if canImport(Sparkle)
            Button("업데이트 확인…") { Updates.check() }
            #endif
        }
    }
}
