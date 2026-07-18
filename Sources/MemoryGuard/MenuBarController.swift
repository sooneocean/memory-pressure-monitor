import AppKit
import MemoryGuardCore

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    var onRefresh: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onNotificationToggle: ((Bool) -> Void)?
    var onLoginItemToggle: ((Bool) -> Void)?
    var onQuit: (() -> Void)?

    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let popoverViewController = PopoverViewController()
    private var notificationStatus = NotificationStatus(
        isEnabled: false,
        isDesiredEnabled: false,
        message: "通知未開啟"
    )
    private var loginItemStatus = LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：未開啟")

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        popover.contentViewController = popoverViewController
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 340, height: 480)
        configureButton()
        popoverViewController.onRefresh = { [weak self] in self?.onRefresh?() }
        popoverViewController.onOpenDashboard = { [weak self] in self?.onOpenDashboard?() }
        popoverViewController.onNotificationToggle = { [weak self] in self?.onNotificationToggle?($0) }
        popoverViewController.onLoginItemToggle = { [weak self] in self?.onLoginItemToggle?($0) }
        popoverViewController.onQuit = { [weak self] in self?.onQuit?() }
    }

    func update(_ presentation: MonitorPresentation) {
        popoverViewController.update(presentation.viewState)
        let title = presentation.viewState.pressureLabel
        statusItem.button?.title = "  \(title)"
        statusItem.button?.contentTintColor = colour(for: presentation.viewState.pressureColor)
    }

    func update(notificationStatus: NotificationStatus) {
        self.notificationStatus = notificationStatus
        popoverViewController.update(notificationStatus: notificationStatus, loginItemStatus: loginItemStatus)
    }

    func update(loginItemStatus: LoginItemStatus) {
        self.loginItemStatus = loginItemStatus
        popoverViewController.update(notificationStatus: notificationStatus, loginItemStatus: loginItemStatus)
    }

    func togglePopover(_ sender: Any? = nil) {
        guard let button = statusItem.button else {
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func configureButton() {
        guard let button = statusItem.button else {
            return
        }
        button.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: "Memory Guard")
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(statusItemPressed(_:))
        button.toolTip = "Memory Guard"
    }

    @objc private func statusItemPressed(_ sender: Any?) {
        togglePopover(sender)
    }

    private func colour(for token: AppColorToken) -> NSColor {
        switch token {
        case .normal: return .systemGreen
        case .warning: return .systemOrange
        case .critical: return .systemRed
        case .unknown: return .secondaryLabelColor
        }
    }
}
