import Foundation
import ServiceManagement

struct LoginItemStatus: Equatable {
    let isEnabled: Bool
    let requiresApproval: Bool
    let message: String
}

@MainActor
final class LoginItemController {
    var onStatusChange: ((LoginItemStatus) -> Void)?
    private(set) var status: LoginItemStatus

    init() {
        status = Self.statusForCurrentService()
    }

    /// This only reads state. Registering and unregistering are reserved for a
    /// direct user toggle in `setEnabled(_:)`.
    func refreshStatus() {
        publish(Self.statusForCurrentService())
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshStatus()
        } catch {
            publish(LoginItemStatus(
                isEnabled: false,
                requiresApproval: false,
                message: "登入啟動設定失敗：\(error.localizedDescription)"
            ))
        }
    }

    private static func statusForCurrentService() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            return LoginItemStatus(isEnabled: true, requiresApproval: false, message: "登入時啟動：已開啟")
        case .requiresApproval:
            return LoginItemStatus(isEnabled: false, requiresApproval: true, message: "登入時啟動：等待系統核准")
        case .notRegistered:
            return LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：未開啟")
        case .notFound:
            return LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：找不到 App 服務")
        @unknown default:
            return LoginItemStatus(isEnabled: false, requiresApproval: false, message: "登入時啟動：狀態未知")
        }
    }

    private func publish(_ status: LoginItemStatus) {
        self.status = status
        onStatusChange?(status)
    }
}
