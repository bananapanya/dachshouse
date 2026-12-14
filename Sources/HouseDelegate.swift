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
        case .keepRunning: return "항상 백그라운드에서 계속 실행"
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
    var openPage: ((Page) -> Void)? {
        didSet {
            guard let openPage, let page = pendingPage else { return }
            if page == .care { model?.care.section = .storage }
            pendingPage = nil
            openPage(page)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let menu = battery?.menuInserted == true || memory?.menuInserted == true ||
            memory?.cpuMenuInserted == true || model?.diskMenuInserted == true ||
            network?.menuInserted == true || model?.dashboardInserted == true || model?.widgetBoard.hasVisibleItems == true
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
        case "disk-low":
            model?.care.section = .storage
            page = .care
        case "battery-low", "battery-high": page = .battery
        default: return
        }
        // A cold start can deliver the response before the SwiftUI window exists.
        if let openPage { openPage(page) } else { pendingPage = page }
    }
}
