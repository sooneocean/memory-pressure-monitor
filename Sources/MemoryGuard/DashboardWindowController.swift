import AppKit
import MemoryGuardCore

@MainActor
final class DashboardWindowController: NSWindowController, NSWindowDelegate {
    private enum ViewIdentifier {
        static let wiredSummary = NSUserInterfaceItemIdentifier("dashboard.summary.wired")
        static let processPane = NSUserInterfaceItemIdentifier("dashboard.pane.process")
        static let eventPane = NSUserInterfaceItemIdentifier("dashboard.pane.events")
    }

    var onVisibilityChange: ((Bool) -> Void)?
    var onRequestTermination: ((TerminationTarget, NSWindow?) -> Void)?

    private let pressureValue = NSTextField(labelWithString: "尚無資料")
    private let activeValue = NSTextField(labelWithString: "—")
    private let wiredValue = NSTextField(labelWithString: "—")
    private let compressedValue = NSTextField(labelWithString: "—")
    private let swapValue = NSTextField(labelWithString: "—")
    private let freshnessValue = NSTextField(labelWithString: "資料可能已過期")
    private let chart = TrendChartView()
    private let outlineController = ProcessOutlineViewController()
    private let eventText = NSTextView()
    private var isVisible = false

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
        publishVisibility(true)
    }

    func update(_ presentation: MonitorPresentation) {
        let state = presentation.viewState
        pressureValue.stringValue = "壓力：\(state.pressureLabel)"
        pressureValue.textColor = colour(for: state.pressureColor)
        activeValue.stringValue = "活躍 \(state.activeText)"
        wiredValue.stringValue = "有線 \(state.wiredText)"
        compressedValue.stringValue = "壓縮 \(state.compressedText)"
        swapValue.stringValue = "交換 \(state.swapText)"
        freshnessValue.stringValue = state.freshnessText
        chart.points = state.history
        outlineController.update(groups: presentation.groups)
        eventText.string = eventCopy(for: state.events)
    }

    func windowWillClose(_ notification: Notification) {
        publishVisibility(false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        publishVisibility(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        publishVisibility(true)
    }

    func windowDidBecomeVisible(_ notification: Notification) {
        publishVisibility(true)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        publishVisibility(window?.occlusionState.contains(.visible) == true)
    }

    private func buildInterface(in window: NSWindow) {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = root

        pressureValue.font = .systemFont(ofSize: 20, weight: .bold)
        freshnessValue.textColor = .secondaryLabelColor
        wiredValue.identifier = ViewIdentifier.wiredSummary
        let cards = NSStackView(views: [pressureValue, activeValue, wiredValue, compressedValue, swapValue])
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
        processPane.identifier = ViewIdentifier.processPane
        processPane.orientation = .vertical
        processPane.alignment = .width
        processPane.spacing = 6
        outlineController.view.translatesAutoresizingMaskIntoConstraints = false
        outlineController.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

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
        eventScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let eventPane = NSStackView(views: [eventTitle, eventScroll])
        eventPane.identifier = ViewIdentifier.eventPane
        eventPane.orientation = .vertical
        eventPane.alignment = .width
        eventPane.spacing = 6

        let lower = NSSplitView()
        lower.isVertical = true
        lower.dividerStyle = .thin
        lower.addArrangedSubview(processPane)
        lower.addArrangedSubview(eventPane)
        lower.translatesAutoresizingMaskIntoConstraints = false
        lower.setContentHuggingPriority(.defaultLow, for: .vertical)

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
            processPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            eventPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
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

    private func publishVisibility(_ visible: Bool) {
        guard visible != isVisible else {
            return
        }
        isVisible = visible
        onVisibilityChange?(visible)
    }
}
