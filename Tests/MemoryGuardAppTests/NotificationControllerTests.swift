import Foundation
import AppKit
import MemoryGuardCore
import Testing
@testable import MemoryGuard

@MainActor
struct NotificationControllerTests {
    @Test func pendingPopoverCheckboxCanCancelBeforeLateGrant() async throws {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)
        let popover = boundPopover(to: controller)
        let checkbox = try #require(notificationCheckbox(in: popover.view))

        checkbox.performClick(nil)
        await adapter.waitForAuthorizationRequest(count: 1)

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == true)
        #expect(checkbox.state == .on)

        checkbox.performClick(nil)
        await settle()

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
        #expect(checkbox.state == .off)
        #expect(await adapter.authorizationRequestCount() == 1)

        await adapter.resolveAuthorization(with: .success(true))
        await settle()

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
        #expect(checkbox.state == .off)
    }

    @Test func pendingPopoverCheckboxCanCancelBeforeLateAuthorizationError() async throws {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)
        let popover = boundPopover(to: controller)
        let checkbox = try #require(notificationCheckbox(in: popover.view))

        checkbox.performClick(nil)
        await adapter.waitForAuthorizationRequest(count: 1)

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == true)
        #expect(checkbox.state == .on)

        checkbox.performClick(nil)
        await settle()
        await adapter.resolveAuthorization(with: .failure(FakeError.denied))
        await settle()

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(controller.status.message == "通知未開啟")
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
        #expect(checkbox.state == .off)
        #expect(await adapter.authorizationRequestCount() == 1)
    }

    @Test func grantedSupersededAuthorizationCannotOverwriteNewerDisabledState() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)

        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 1)
        await controller.setEnabled(false)
        await adapter.resolveAuthorization(with: .success(true))
        await enableTask.value

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.message == "通知未開啟")
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
    }

    @Test func failedSupersededAuthorizationCannotOverwriteNewerDisabledState() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)

        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 1)
        await controller.setEnabled(false)
        await adapter.resolveAuthorization(with: .failure(FakeError.denied))
        await enableTask.value

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.message == "通知未開啟")
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
    }

    @Test func deniedAuthorizationResetsDesiredStateSoRetryRequestsAuthorizationAgain() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)

        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 1)
        await adapter.resolveAuthorization(with: .success(false))
        await enableTask.value

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)

        let retryTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 2)
        #expect(await adapter.authorizationRequestCount() == 2)
        await adapter.resolveAuthorization(with: .success(true))
        await retryTask.value
        #expect(controller.status.isEnabled == true)
        #expect(controller.status.isDesiredEnabled == true)
    }

    @Test func failedAuthorizationResetsDesiredStateSoRetryRequestsAuthorizationAgain() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)

        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 1)
        await adapter.resolveAuthorization(with: .failure(FakeError.denied))
        await enableTask.value

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)

        let retryTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 2)
        #expect(await adapter.authorizationRequestCount() == 2)
        await adapter.resolveAuthorization(with: .success(true))
        await retryTask.value
        #expect(controller.status.isEnabled == true)
        #expect(controller.status.isDesiredEnabled == true)
    }

    @Test func deliveryFailureResetsDesiredStateSoRetryRequestsAuthorizationAgain() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)
        await enableNotifications(controller, with: adapter, requestNumber: 1)

        controller.deliver(event())
        await adapter.waitForScheduleRequest()
        await adapter.resolveSchedule(with: .failure(FakeError.deliveryFailed))
        await settle()

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.isDesiredEnabled == false)
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)

        let retryTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: 2)
        #expect(await adapter.authorizationRequestCount() == 2)
        await adapter.resolveAuthorization(with: .success(true))
        await retryTask.value
        #expect(controller.status.isEnabled == true)
        #expect(controller.status.isDesiredEnabled == true)
    }

    @Test func lateDeliveryFailureCannotOverwriteNewerEnabledGeneration() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)
        await enableNotifications(controller, with: adapter, requestNumber: 1)

        controller.deliver(event())
        await adapter.waitForScheduleRequest()
        await controller.setEnabled(false)
        await enableNotifications(controller, with: adapter, requestNumber: 2)
        await adapter.resolveSchedule(with: .failure(FakeError.deliveryFailed))
        await settle()

        #expect(controller.status.isEnabled == true)
        #expect(controller.status.isDesiredEnabled == true)
        #expect(controller.status.message == "通知已開啟")
        #expect(defaults.bool(forKey: "notificationsEnabled") == true)
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "NotificationControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func enableNotifications(
        _ controller: NotificationController,
        with adapter: ControlledNotificationAdapter,
        requestNumber: Int
    ) async {
        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest(count: requestNumber)
        await adapter.resolveAuthorization(with: .success(true))
        await enableTask.value
    }

    private func boundPopover(
        to controller: NotificationController
    ) -> PopoverViewController {
        let popover = PopoverViewController()
        _ = popover.view
        let loginStatus = LoginItemStatus(
            isEnabled: false,
            requiresApproval: false,
            message: "登入時啟動：未開啟"
        )
        popover.update(
            notificationStatus: controller.status,
            loginItemStatus: loginStatus
        )
        controller.onStatusChange = { status in
            popover.update(
                notificationStatus: status,
                loginItemStatus: loginStatus
            )
        }
        popover.onNotificationToggle = { enabled in
            Task { await controller.setEnabled(enabled) }
        }
        return popover
    }

    private func notificationCheckbox(in root: NSView) -> NSButton? {
        if let button = root as? NSButton,
           button.identifier?.rawValue == "popover.toggle.notifications"
        {
            return button
        }
        for subview in root.subviews {
            if let button = notificationCheckbox(in: subview) {
                return button
            }
        }
        return nil
    }

    private func event() -> PressureEvent {
        PressureEvent(
            timestamp: Date(timeIntervalSince1970: 1_000),
            level: .warning,
            topGroups: [],
            footprintGrowthBytes: nil,
            activeBytes: 0,
            wiredBytes: 0,
            compressedBytes: 0,
            swapUsedBytes: 0
        )
    }

    private func settle() async {
        for _ in 0..<10 {
            await Task.yield()
        }
    }
}

private enum FakeError: LocalizedError {
    case denied
    case deliveryFailed

    var errorDescription: String? {
        switch self {
        case .denied: return "測試授權失敗"
        case .deliveryFailed: return "測試傳送失敗"
        }
    }
}

private actor ControlledNotificationAdapter: NotificationScheduling {
    private var authorizationContinuations: [CheckedContinuation<Bool, Error>] = []
    private var authorizationWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var authorizationRequests = 0
    private var scheduleContinuations: [CheckedContinuation<Void, Error>] = []
    private var scheduleWaiters: [CheckedContinuation<Void, Never>] = []

    func requestAuthorization() async throws -> Bool {
        authorizationRequests += 1
        let readyWaiters = authorizationWaiters.filter { $0.0 <= authorizationRequests }
        authorizationWaiters.removeAll { $0.0 <= authorizationRequests }
        for (_, waiter) in readyWaiters {
            waiter.resume()
        }
        return try await withCheckedThrowingContinuation { continuation in
            authorizationContinuations.append(continuation)
        }
    }

    func schedule(title: String, body: String) async throws {
        for waiter in scheduleWaiters {
            waiter.resume()
        }
        scheduleWaiters.removeAll()
        try await withCheckedThrowingContinuation { continuation in
            scheduleContinuations.append(continuation)
        }
    }

    func waitForAuthorizationRequest(count: Int) async {
        guard authorizationRequests < count else {
            return
        }
        await withCheckedContinuation { continuation in
            authorizationWaiters.append((count, continuation))
        }
    }

    func resolveAuthorization(with result: Result<Bool, Error>) {
        guard !authorizationContinuations.isEmpty else {
            return
        }
        let continuation = authorizationContinuations.removeFirst()
        switch result {
        case let .success(granted):
            continuation.resume(returning: granted)
        case let .failure(error):
            continuation.resume(throwing: error)
        }
    }

    func authorizationRequestCount() -> Int {
        authorizationRequests
    }

    func waitForScheduleRequest() async {
        guard scheduleContinuations.isEmpty else {
            return
        }
        await withCheckedContinuation { continuation in
            scheduleWaiters.append(continuation)
        }
    }

    func resolveSchedule(with result: Result<Void, Error>) {
        guard !scheduleContinuations.isEmpty else {
            return
        }
        let continuation = scheduleContinuations.removeFirst()
        switch result {
        case .success:
            continuation.resume()
        case let .failure(error):
            continuation.resume(throwing: error)
        }
    }
}
