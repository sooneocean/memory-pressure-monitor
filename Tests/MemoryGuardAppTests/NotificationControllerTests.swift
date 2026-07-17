import Foundation
import MemoryGuardCore
import Testing
@testable import MemoryGuard

@MainActor
struct NotificationControllerTests {
    @Test func grantedSupersededAuthorizationCannotOverwriteNewerDisabledState() async {
        let adapter = ControlledNotificationAdapter()
        let defaults = makeDefaults()
        let controller = NotificationController(adapter: adapter, defaults: defaults)

        let enableTask = Task { await controller.setEnabled(true) }
        await adapter.waitForAuthorizationRequest()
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
        await adapter.waitForAuthorizationRequest()
        await controller.setEnabled(false)
        await adapter.resolveAuthorization(with: .failure(FakeError.denied))
        await enableTask.value

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.message == "通知未開啟")
        #expect(defaults.bool(forKey: "notificationsEnabled") == false)
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "NotificationControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

private enum FakeError: LocalizedError {
    case denied

    var errorDescription: String? { "測試授權失敗" }
}

private actor ControlledNotificationAdapter: NotificationScheduling {
    private var authorizationContinuation: CheckedContinuation<Bool, Error>?
    private var requestWaiters: [CheckedContinuation<Void, Never>] = []

    func requestAuthorization() async throws -> Bool {
        for waiter in requestWaiters {
            waiter.resume()
        }
        requestWaiters.removeAll()
        return try await withCheckedThrowingContinuation { continuation in
            authorizationContinuation = continuation
        }
    }

    func schedule(title: String, body: String) async throws {}

    func waitForAuthorizationRequest() async {
        guard authorizationContinuation == nil else {
            return
        }
        await withCheckedContinuation { continuation in
            requestWaiters.append(continuation)
        }
    }

    func resolveAuthorization(with result: Result<Bool, Error>) {
        let continuation = authorizationContinuation
        authorizationContinuation = nil
        switch result {
        case let .success(granted):
            continuation?.resume(returning: granted)
        case let .failure(error):
            continuation?.resume(throwing: error)
        }
    }
}
