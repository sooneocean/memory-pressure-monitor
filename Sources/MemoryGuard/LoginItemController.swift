import Foundation
import ServiceManagement

struct LoginItemStatus: Equatable {
    let isEnabled: Bool
    let requiresApproval: Bool
    let message: String
}

protocol LoginItemService: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

final class MainAppLoginItemService: LoginItemService {
    private let service: SMAppService

    init(service: SMAppService = .mainApp) {
        self.service = service
    }

    var status: SMAppService.Status {
        service.status
    }

    func register() throws {
        try service.register()
    }

    func unregister() throws {
        try service.unregister()
    }
}

@MainActor
final class LoginItemController {
    var onStatusChange: ((LoginItemStatus) -> Void)?
    private(set) var status: LoginItemStatus
    private let service: LoginItemService

    init(service: LoginItemService = MainAppLoginItemService()) {
        self.service = service
        status = Self.status(for: service.status)
    }

    /// This only reads state. Registering and unregistering are reserved for a
    /// direct user toggle in `setEnabled(_:)`.
    func refreshStatus() {
        publish(Self.status(for: service.status))
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            refreshStatus()
        } catch {
            publish(Self.status(for: service.status, error: error))
        }
    }

    private static func status(
        for serviceStatus: SMAppService.Status,
        error: Error? = nil
    ) -> LoginItemStatus {
        let status: LoginItemStatus
        switch serviceStatus {
        case .enabled:
            status = LoginItemStatus(isEnabled: true, requiresApproval: false, message: "登入時啟動：已開啟")
        case .requiresApproval:
            status = LoginItemStatus(isEnabled: false, requiresApproval: true, message: "登入時啟動：等待系統核准")
        case .notRegistered:
            status = LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：未開啟")
        case .notFound:
            status = LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：找不到 App 服務")
        @unknown default:
            status = LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：狀態未知")
        }
        guard let error else {
            return status
        }
        return LoginItemStatus(
            isEnabled: status.isEnabled,
            requiresApproval: status.requiresApproval,
            message: "\(status.message) · 登入啟動設定失敗：\(error.localizedDescription)"
        )
    }

    private func publish(_ status: LoginItemStatus) {
        self.status = status
        onStatusChange?(status)
    }
}
