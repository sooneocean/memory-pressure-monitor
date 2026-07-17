import ServiceManagement
import Testing
@testable import MemoryGuard

@MainActor
struct LoginItemControllerTests {
    @Test func unregisterFailurePublishesActualEnabledStatusAndError() {
        let service = FakeLoginItemService(status: .enabled, unregisterError: FakeError.blocked)
        let controller = LoginItemController(service: service)

        controller.setEnabled(false)

        #expect(controller.status.isEnabled == true)
        #expect(controller.status.requiresApproval == false)
        #expect(controller.status.message.contains("登入時啟動：已開啟"))
        #expect(controller.status.message.contains("測試服務失敗"))
    }

    @Test func registerFailurePublishesActualRequiresApprovalStatusAndError() {
        let service = FakeLoginItemService(status: .requiresApproval, registerError: FakeError.blocked)
        let controller = LoginItemController(service: service)

        controller.setEnabled(true)

        #expect(controller.status.isEnabled == false)
        #expect(controller.status.requiresApproval == true)
        #expect(controller.status.message.contains("登入時啟動：等待系統核准"))
        #expect(controller.status.message.contains("測試服務失敗"))
    }
}

private enum FakeError: LocalizedError {
    case blocked

    var errorDescription: String? { "測試服務失敗" }
}

private final class FakeLoginItemService: LoginItemService {
    var status: SMAppService.Status
    private let registerError: Error?
    private let unregisterError: Error?

    init(
        status: SMAppService.Status,
        registerError: Error? = nil,
        unregisterError: Error? = nil
    ) {
        self.status = status
        self.registerError = registerError
        self.unregisterError = unregisterError
    }

    func register() throws {
        if let registerError {
            throw registerError
        }
    }

    func unregister() throws {
        if let unregisterError {
            throw unregisterError
        }
    }
}
