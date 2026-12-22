import AppKit
import UserNotifications

func requestHouseNotifications() async -> Bool {
    (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
}

enum WindowClosePolicy: String, CaseIterable {
    case followMenu, keepRunning, quit

    var label: String {
        switch self {
        case .followMenu: return "메뉴 막대나 위젯 사용 시 계속 실행"
        case .keepRunning: return "백그라운드에서 계속 실행"
        case .quit: return "앱 종료"
        }
    }

    func shouldQuit(hasMenu: Bool) -> Bool {
        switch self {
        case .followMenu: return !hasMenu
        case .keepRunning: return false
        case .quit: return true
        }
    }
}

@MainActor final class HouseDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var model: HouseModel?
    weak var battery: BatteryMonitor?
    weak var memory: MemoryMonitor?
    weak var network: NetworkMonitor?
    private var pendingPage: Page?
    private var quitting = false
    var openPage: ((Page) -> Void)? {
        didSet {
            guard openPage != nil, let page = pendingPage else { return }
            pendingPage = nil
            show(page)
        }
    }
    /// Only alerts open pages this way, so each page has one tab that explains the alert.
    private func show(_ page: Page) {
        if page == .care { model?.care.section = .storage }
        if page == .diagnosis { model?.diagnosisTab = .tracking }
        openPage?(page)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Quits once nothing is being moved. Not with .terminateLater: AppKit then waits inside the call that asked, and when
    /// that came from the main queue, as from an updater, the move could never report that it has ended.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.mustFinish else { return .terminateNow }
        guard !quitting else { return .terminateCancel }
        quitting = true
        Task {
            var checks = 0
            while model.mustFinish {
                if checks == 10 { model.notice = Notice(title: "파일을 옮기는 중", detail: "모두 옮긴 뒤 앱을 종료합니다.") }
                checks += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
            quitting = false
            sender.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        }
        return .terminateCancel
    }

    /// macOS drops the request by itself. This leaves the record of when and why it ended.
    func applicationWillTerminate(_ notification: Notification) {
        model?.awake.stop(.quit)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let menu = battery?.menuInserted == true || memory?.menuInserted == true ||
            memory?.cpuMenuInserted == true || model?.diskMenuInserted == true ||
            network?.menuInserted == true || model?.dashboardInserted == true || model?.widgetBoard.hasVisibleItems == true ||
            model?.awake.session != nil
        return (model?.closePolicy ?? .followMenu).shouldQuit(hasMenu: menu)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await routeNotification(response.notification.request.identifier)
    }

    func routeNotification(_ identifier: String) {
        let page: Page
        switch identifier {
        case "memory": page = .memory
        case "growth": page = .diagnosis
        case "disk-low": page = .care
        case "battery-low", "battery-high": page = .battery
        default: return
        }
        // A cold start can deliver the response before the SwiftUI window exists.
        if openPage == nil { pendingPage = page } else { show(page) }
    }
}
