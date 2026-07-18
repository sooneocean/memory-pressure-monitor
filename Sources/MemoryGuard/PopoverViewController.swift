import AppKit
import MemoryGuardCore

@MainActor
final class PopoverViewController: NSViewController {
    var onRefresh: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onNotificationToggle: ((Bool) -> Void)?
    var onLoginItemToggle: ((Bool) -> Void)?
    var onQuit: (() -> Void)?

    private let pressureLabel = NSTextField(labelWithString: "尚無資料")
    private let freshnessLabel = NSTextField(labelWithString: "資料可能已過期")
    private let activeValue = NSTextField(labelWithString: "—")
    private let wiredValue = NSTextField(labelWithString: "—")
    private let compressedValue = NSTextField(labelWithString: "—")
    private let swapValue = NSTextField(labelWithString: "—")
    private let groupHeader = NSTextField(labelWithString: "程序用量（前 5 名）")
    private let groupStack = NSStackView()
    private let processStatusLabel = NSTextField(labelWithString: "尚未完成程序掃描")
    private let notificationToggle = NSButton(checkboxWithTitle: "通知未開啟", target: nil, action: nil)
    private let loginItemToggle = NSButton(checkboxWithTitle: "登入時啟動：未開啟", target: nil, action: nil)
    private let serviceStatusLabel = NSTextField(labelWithString: "")
    private var notificationStatus = NotificationStatus(
        isEnabled: false,
        isDesiredEnabled: false,
        message: "通知未開啟"
    )
    private var loginItemStatus = LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：未開啟")
    private var state = AppViewState.make(
        snapshot: nil,
        groups: nil,
        history: [],
        events: [],
        isStale: true,
        growthByGroup: [:]
    )

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        let title = NSTextField(labelWithString: "Memory Guard")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        pressureLabel.font = .systemFont(ofSize: 20, weight: .bold)
        freshnessLabel.textColor = .secondaryLabelColor
        groupHeader.font = .systemFont(ofSize: 13, weight: .semibold)
        processStatusLabel.textColor = .secondaryLabelColor
        processStatusLabel.lineBreakMode = .byWordWrapping
        serviceStatusLabel.textColor = .secondaryLabelColor
        serviceStatusLabel.lineBreakMode = .byWordWrapping

        groupStack.orientation = .vertical
        groupStack.alignment = .leading
        groupStack.spacing = 3

        let memoryGrid = NSGridView(views: [
            [metric("活躍", activeValue), metric("有線", wiredValue)],
            [metric("壓縮", compressedValue), metric("交換", swapValue)],
        ])
        memoryGrid.rowSpacing = 6
        memoryGrid.columnSpacing = 16

        let refresh = button("重新整理", action: #selector(refreshPressed))
        let dashboard = button("開啟儀表板", action: #selector(dashboardPressed))
        let quit = button("結束", action: #selector(quitPressed))
        notificationToggle.target = self
        notificationToggle.action = #selector(notificationPressed)
        notificationToggle.identifier = NSUserInterfaceItemIdentifier(
            "popover.toggle.notifications"
        )
        loginItemToggle.target = self
        loginItemToggle.action = #selector(loginItemPressed)

        let actionRow = NSStackView(views: [refresh, dashboard, quit])
        actionRow.orientation = .horizontal
        actionRow.spacing = 8

        let stack = NSStackView(views: [
            title,
            pressureLabel,
            freshnessLabel,
            memoryGrid,
            separator(),
            groupHeader,
            groupStack,
            processStatusLabel,
            separator(),
            notificationToggle,
            loginItemToggle,
            serviceStatusLabel,
            actionRow,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16),
            root.widthAnchor.constraint(equalToConstant: 340),
            root.heightAnchor.constraint(equalToConstant: 480),
        ])
        update(state)
        update(notificationStatus: notificationStatus, loginItemStatus: loginItemStatus)
    }

    func update(_ state: AppViewState) {
        self.state = state
        guard isViewLoaded else {
            return
        }
        pressureLabel.stringValue = "記憶體壓力：\(state.pressureLabel)"
        pressureLabel.textColor = colour(for: state.pressureColor)
        freshnessLabel.stringValue = state.freshnessText
        activeValue.stringValue = state.activeText
        wiredValue.stringValue = state.wiredText
        compressedValue.stringValue = state.compressedText
        swapValue.stringValue = state.swapText
        processStatusLabel.stringValue = state.processEmptyText ?? ""

        groupStack.arrangedSubviews.forEach {
            groupStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for group in state.topGroups {
            let row = NSTextField(labelWithString: "\(group.name)  \(group.footprintText)  \(group.growthText)")
            row.lineBreakMode = .byTruncatingTail
            row.maximumNumberOfLines = 1
            groupStack.addArrangedSubview(row)
        }
        if state.topGroups.isEmpty, state.processEmptyText == nil {
            groupStack.addArrangedSubview(NSTextField(labelWithString: "沒有可列出的程序"))
        }
    }

    func update(notificationStatus: NotificationStatus, loginItemStatus: LoginItemStatus) {
        self.notificationStatus = notificationStatus
        self.loginItemStatus = loginItemStatus
        guard isViewLoaded else {
            return
        }
        notificationToggle.state = notificationStatus.isDesiredEnabled ? .on : .off
        notificationToggle.title = notificationStatus.isEnabled
            ? "通知已開啟"
            : (notificationStatus.isDesiredEnabled ? "通知開啟中" : "通知未開啟")
        loginItemToggle.state = loginItemStatus.isEnabled ? .on : .off
        loginItemToggle.title = loginItemStatus.requiresApproval
            ? "登入時啟動：等待系統核准"
            : (loginItemStatus.isEnabled ? "登入時啟動：已開啟" : "登入時啟動：未開啟")
        serviceStatusLabel.stringValue = [notificationStatus.message, loginItemStatus.message]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    @objc private func refreshPressed() { onRefresh?() }
    @objc private func dashboardPressed() { onOpenDashboard?() }
    @objc private func quitPressed() { onQuit?() }
    @objc private func notificationPressed() { onNotificationToggle?(notificationToggle.state == .on) }
    @objc private func loginItemPressed() { onLoginItemToggle?(loginItemToggle.state == .on) }

    private func metric(_ name: String, _ value: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: name)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [label, value])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        return stack
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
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
