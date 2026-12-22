import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Only release.sh links Sparkle, so a source build needs no download and never replaces itself with a published one.
@MainActor final class Updates: NSObject, ObservableObject {
    static let shared = Updates()
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    /// The version of a published update this copy has not installed.
    @Published private(set) var available: String? {
        // Marks the Dock icon too, since the title bar badge is gone while the main window is closed.
        didSet { NSApp?.dockTile.badgeLabel = available == nil ? nil : "↑" }
    }
    /// True once a check found that no newer version is published.
    @Published private(set) var upToDate = false
    /// A newer version that is published but not offered: the user skipped it, or this Mac cannot run it.
    @Published private(set) var passedOver: String?
    /// Why the last check failed, if it did.
    @Published private(set) var failure: String?
    #if canImport(Sparkle)
    let canUpdate = true
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    var automaticChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }
    func start() {
        controller.startUpdater()
        // Shows the title bar badge on launch instead of after the next daily check. Reads the feed only.
        if automaticChecks { controller.updater.checkForUpdateInformation() }
    }
    func check() { controller.checkForUpdates(nil) }
    #else
    let canUpdate = false
    var automaticChecks: Bool {
        get { false }
        set {}
    }
    func start() {}
    func check() {}
    #endif
}
#if canImport(Sparkle)
extension Updates: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            self.available = version
            self.passedOver = nil
            self.upToDate = false
            self.failure = nil
        }
    }
    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let info = (error as NSError).userInfo
        let reason = (info[SPUNoUpdateFoundReasonKey] as? NSNumber)?.int32Value
        let latest = [SPUNoUpdateFoundReason.onLatestVersion, .onNewerThanLatestVersion].contains { $0.rawValue == reason }
        let newest = (info[SPULatestAppcastItemFoundKey] as? SUAppcastItem)?.displayVersionString
        Task { @MainActor in
            self.available = nil
            self.passedOver = latest ? nil : newest
            self.upToDate = latest
            self.failure = nil
        }
    }
    /// Sparkle stops offering a skipped version without reporting another check, which would leave the badges up.
    nonisolated func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem,
                             state: SPUUserUpdateState) {
        guard choice == .skip else { return }
        let version = updateItem.displayVersionString
        Task { @MainActor in
            self.available = nil
            self.passedOver = version
        }
    }
    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let error = error as NSError
        // No update and a canceled install are outcomes, not failures.
        guard error.domain != SUSparkleErrorDomain
                || ![Int(SUError.noUpdateError.rawValue), Int(SUError.installationCanceledError.rawValue)].contains(error.code)
        else { return }
        let reason = error.localizedDescription
        Task { @MainActor in self.failure = reason }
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

/// The badge at the right end of the main window's title bar while a newer version is known.
struct UpdateBadge: View {
    @ObservedObject private var updates = Updates.shared
    var body: some View {
        if let version = updates.available {
            Button { updates.check() } label: {
                Label("새 버전 \(version)", systemImage: "arrow.down.circle")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Ink.badge, in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain)
                .help("DachsHouse \(version) · 눌러서 업데이트 화면 열기")
                .padding(.trailing, 10)
                .frame(maxHeight: .infinity)
        }
    }
}

/// Puts `UpdateBadge` in the title bar as a trailing accessory, so the title bar keeps its height and
/// nothing moves while there is no update.
struct UpdateBadgeAccessory: NSViewRepresentable {
    final class Anchor: NSView {
        private var accessory: NSTitlebarAccessoryViewController?
        private var watch: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, accessory == nil else { return }
            let host = NSHostingView(rootView: UpdateBadge())
            let controller = NSTitlebarAccessoryViewController()
            controller.layoutAttribute = .trailing
            controller.view = host
            window.addTitlebarAccessoryViewController(controller)
            accessory = controller
            let updates = Updates.shared
            watch = updates.$available.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.resize() }
            resize()
        }

        private func resize() {
            guard let accessory, let host = accessory.view as? NSHostingView<UpdateBadge> else { return }
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            host.frame.size = NSSize(width: size.width, height: max(size.height, 28))
            accessory.isHidden = Updates.shared.available == nil
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}

/// Settings › 일반 › 업데이트.
struct UpdateSettings: View {
    @ObservedObject private var updates = Updates.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("업데이트").font(.headline)
            HStack {
                Toggle("업데이트 자동 확인", isOn: $updates.automaticChecks)
                Spacer()
                Button("지금 확인") { updates.check() }.buttonStyle(ActionStyle())
            }.disabled(!updates.canUpdate)
            Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if !updates.canUpdate {
                Text("개발용 빌드는 업데이트를 확인하지 않습니다.").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
    }

    private var status: String {
        let current = "현재 버전 " + Updates.version
        if let version = updates.available ?? updates.passedOver { return current + " · 새 버전 " + version }
        if let failure = updates.failure { return current + " · 확인 실패: " + failure }
        if updates.upToDate { return current + " · 최신 버전" }
        return current
    }
}
