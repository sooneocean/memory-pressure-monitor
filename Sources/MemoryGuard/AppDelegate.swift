import AppKit
import MemoryGuardCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let coordinator = MonitorCoordinator()
    private let notificationController = NotificationController()
    private let loginItemController = LoginItemController()
    private let menuBarController = MenuBarController()
    private let dashboardController = DashboardWindowController()
    private lazy var actionController = ProcessActionController(coordinator: coordinator)

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureBindings()
        menuBarController.update(notificationStatus: notificationController.status)
        menuBarController.update(loginItemStatus: loginItemController.status)
        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    private func configureBindings() {
        coordinator.onStateChange = { [weak self] presentation in
            guard let self else { return }
            menuBarController.update(presentation)
            dashboardController.update(presentation)
        }
        coordinator.onPressureEvent = { [weak self] event in
            self?.notificationController.deliver(event)
        }

        notificationController.onStatusChange = { [weak self] status in
            self?.menuBarController.update(notificationStatus: status)
        }
        loginItemController.onStatusChange = { [weak self] status in
            self?.menuBarController.update(loginItemStatus: status)
        }

        menuBarController.onRefresh = { [weak self] in self?.coordinator.refreshImmediately() }
        menuBarController.onOpenDashboard = { [weak self] in self?.dashboardController.show() }
        menuBarController.onNotificationToggle = { [weak self] enabled in
            guard let self else { return }
            Task { await self.notificationController.setEnabled(enabled) }
        }
        menuBarController.onLoginItemToggle = { [weak self] enabled in
            self?.loginItemController.setEnabled(enabled)
        }
        menuBarController.onQuit = { NSApp.terminate(nil) }

        dashboardController.onVisibilityChange = { [weak self] visible in
            self?.coordinator.setDashboardVisible(visible)
        }
        dashboardController.onRequestTermination = { [weak self] target, window in
            self?.actionController.confirmAndTerminate(target: target, from: window)
        }
    }
}
