import AppKit
import MemoryGuardCore

@MainActor
final class DashboardWindowController: NSWindowController, NSWindowDelegate {
    var onVisibilityChange: ((Bool) -> Void)?
    var onRequestTermination: ((TerminationTarget, NSWindow?) -> Void)?

    private let pressureValue = NSTextField(labelWithString: "尚無資料")
    private let activeValue = NSTextField(labelWithString: "—")
    private let compressedValue = NSTextField(labelWithString: "—")
    private let swapValue = NSTextField(labelWithString: "—")
    private let freshnessValue = NSTextField(labelWithString: "資料可能已過期")
    private let chart = TrendChartView()
    private let outlineController = ProcessOutlineViewController()
    private let eventText = NSTextView()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Memory Guard 儀表板"
        window.minSize = NSSize(width: 760, height: 540)
        super.init(window: window)
        window.delegate = self
        buildInterface(in: window)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        onVisibilityChange?(true)
    }

    func update(_ presentation: MonitorPresentation) {
        let state = presentation.viewState
        pressureValue.stringValue = "壓力：\(state.pressureLabel)"
        pressureValue.textColor = colour(for: state.pressureColor)
        activeValue.stringValue = "活躍 \(state.activeText)"
        compressedValue.stringValue = "壓縮 \(state.compressedText)"
        swapValue.stringValue = "交換 \(state.swapText)"
        freshnessValue.stringValue = state.freshnessText
        chart.points = state.history
        outlineController.update(groups: presentation.groups)
        eventText.string = eventCopy(for: state.events)
    }

    func windowWillClose(_ notification: Notification) {
        onVisibilityChange?(false)
    }

    private func buildInterface(in window: NSWindow) {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = root

        pressureValue.font = .systemFont(ofSize: 20, weight: .bold)
        freshnessValue.textColor = .secondaryLabelColor
        let cards = NSStackView(views: [pressureValue, activeValue, compressedValue, swapValue])
        cards.orientation = .horizontal
        cards.distribution = .fillEqually
        cards.spacing = 10

        let trendTitle = NSTextField(labelWithString: "24 小時壓力趨勢")
        trendTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        chart.translatesAutoresizingMaskIntoConstraints = false
        chart.heightAnchor.constraint(equalToConstant: 190).isActive = true

        let processTitle = NSTextField(labelWithString: "程序群組與子樹")
        processTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        let terminate = NSButton(title: "安全結束選取群組", target: self, action: #selector(terminateSelected))
        terminate.bezelStyle = .rounded
        let processHeader = NSStackView(views: [processTitle, terminate])
        processHeader.orientation = .horizontal
        processHeader.spacing = 10

        let processPane = NSStackView(views: [processHeader, outlineController.view])
        processPane.orientation = .vertical
        processPane.alignment = .leading
        processPane.spacing = 6
        outlineController.view.translatesAutoresizingMaskIntoConstraints = false
        outlineController.view.widthAnchor.constraint(greaterThanOrEqualToConstant: 440).isActive = true

        let eventTitle = NSTextField(labelWithString: "壓力事件")
        eventTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        eventText.isEditable = false
        eventText.isSelectable = true
        eventText.backgroundColor = .textBackgroundColor
        eventText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        let eventScroll = NSScrollView()
        eventScroll.documentView = eventText
        eventScroll.hasVerticalScroller = true
        eventScroll.translatesAutoresizingMaskIntoConstraints = false
        eventScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        let eventPane = NSStackView(views: [eventTitle, eventScroll])
        eventPane.orientation = .vertical
        eventPane.alignment = .leading
        eventPane.spacing = 6

        let lower = NSStackView(views: [processPane, eventPane])
        lower.orientation = .horizontal
        lower.distribution = .fillEqually
        lower.spacing = 16
        lower.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [cards, freshnessValue, trendTitle, chart, lower])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            cards.widthAnchor.constraint(equalTo: stack.widthAnchor),
            chart.widthAnchor.constraint(equalTo: stack.widthAnchor),
            lower.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @objc private func terminateSelected() {
        guard let target = outlineController.selectedTerminationTarget else {
            let alert = NSAlert()
            alert.messageText = "請先選擇一個程序群組"
            alert.informativeText = "選取群組或其子程序後，才能重新驗證並顯示安全結束確認。"
            alert.addButton(withTitle: "好")
            alert.beginSheetModal(for: window!)
            return
        }
        onRequestTermination?(target, window)
    }

    private func eventCopy(for events: [PressureEvent]) -> String {
        guard !events.isEmpty else {
            return "過去 24 小時沒有可顯示的壓力事件。"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return events.suffix(30).reversed().map { event in
            let level = event.level == .critical ? "嚴重" : "警告"
            let groups = event.topGroups.prefix(3).map(\.name).joined(separator: "、")
            return "\(formatter.string(from: event.timestamp))  \(level)\(groups.isEmpty ? "" : " · \(groups)")"
        }.joined(separator: "\n")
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
