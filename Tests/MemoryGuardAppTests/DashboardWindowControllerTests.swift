import AppKit
import MemoryGuardCore
import Testing
@testable import MemoryGuard

@MainActor
struct DashboardWindowControllerTests {
    @Test func dashboardDoesNotExposeUnsupportedVisibilityDelegateSelector() {
        let controller = DashboardWindowController()

        #expect(controller.responds(to: NSSelectorFromString("windowDidBecomeVisible:")) == false)
    }

    @Test func visibilityChangesFollowOrderOutOcclusionShowAndCloseWithoutDuplicates() throws {
        let controller = DashboardWindowController()
        let window = try #require(controller.window)
        var visibility: [Bool] = []
        controller.onVisibilityChange = { visibility.append($0) }

        controller.show()
        window.orderOut(nil)
        #expect(window.isVisible == false)
        let occlusionChange = Notification(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        controller.windowDidChangeOcclusionState(occlusionChange)
        controller.windowDidChangeOcclusionState(occlusionChange)
        controller.show()
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))

        #expect(visibility == [true, false, true, false])
    }

    @Test func deminiaturizeRestoresVisibilityAndRepeatedCallbacksAreDeduplicated() throws {
        let controller = DashboardWindowController()
        let window = try #require(controller.window)
        var visibility: [Bool] = []
        controller.onVisibilityChange = { visibility.append($0) }

        controller.show()
        controller.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: window))
        controller.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: window))
        controller.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: window))
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))

        #expect(visibility == [true, false, true, false])
    }

    @Test func dashboardLayoutAt900By640KeepsScrollablePanesInBoundsAndShowsWiredSummary() throws {
        try assertDashboardLayout(contentSize: NSSize(width: 900, height: 640))
    }

    @Test func dashboardLayoutAt760By540KeepsScrollablePanesInBoundsAndShowsWiredSummary() throws {
        try assertDashboardLayout(contentSize: NSSize(width: 760, height: 540))
    }

    private func assertDashboardLayout(contentSize: NSSize) throws {
        let controller = DashboardWindowController()
        let window = try #require(controller.window)
        window.setContentSize(contentSize)
        controller.update(presentation())

        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()

        let processPane = try #require(
            view(withIdentifier: NSUserInterfaceItemIdentifier("dashboard.pane.process"), in: content)
        )
        let eventPane = try #require(
            view(withIdentifier: NSUserInterfaceItemIdentifier("dashboard.pane.events"), in: content)
        )
        let wiredSummary = try #require(
            view(withIdentifier: NSUserInterfaceItemIdentifier("dashboard.summary.wired"), in: content) as? NSTextField
        )
        let processScroll = try #require(firstScrollView(in: processPane))
        let eventScroll = try #require(firstScrollView(in: eventPane))

        let processFrame = content.convert(processPane.bounds, from: processPane)
        let eventFrame = content.convert(eventPane.bounds, from: eventPane)
        #expect(content.bounds.contains(processFrame))
        #expect(content.bounds.contains(eventFrame))
        #expect(processFrame.intersects(eventFrame) == false)
        #expect(processScroll.bounds.height >= 80)
        #expect(eventScroll.bounds.height >= 80)
        #expect(wiredSummary.stringValue == "有線 4 KB")
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let scrollView = firstScrollView(in: subview) {
                return scrollView
            }
        }
        return nil
    }

    private func view(withIdentifier identifier: NSUserInterfaceItemIdentifier, in root: NSView) -> NSView? {
        if root.identifier == identifier {
            return root
        }
        for subview in root.subviews {
            if let match = view(withIdentifier: identifier, in: subview) {
                return match
            }
        }
        return nil
    }

    private func presentation() -> MonitorPresentation {
        MonitorPresentation(
            viewState: AppViewState(
                pressureLabel: "正常",
                pressureColor: .normal,
                freshnessText: "資料為最新",
                activeText: "2 KB",
                wiredText: "4 KB",
                compressedText: "5 KB",
                swapText: "6 KB",
                topGroups: [],
                allGroups: [],
                processEmptyText: nil,
                history: [],
                events: []
            ),
            snapshot: nil,
            groups: []
        )
    }
}
