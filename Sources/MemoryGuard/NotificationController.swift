import Foundation
import UserNotifications
import MemoryGuardCore

struct NotificationStatus: Equatable {
    /// Whether notification delivery is currently effective.
    let isEnabled: Bool
    /// The user's current checkbox intent, including pending authorization.
    let isDesiredEnabled: Bool
    let message: String
}

/// A narrow adapter keeps the permission boundary injectable and makes it
/// impossible for the view layer to request permission by accident.
protocol NotificationScheduling: AnyObject {
    func requestAuthorization() async throws -> Bool
    func schedule(title: String, body: String) async throws
}

final class UserNotificationAdapter: NotificationScheduling {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func schedule(title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "memory-guard-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try await center.add(request)
    }
}

@MainActor
final class NotificationController {
    private enum Key {
        static let isEnabled = "notificationsEnabled"
    }

    var onStatusChange: ((NotificationStatus) -> Void)?

    private let adapter: NotificationScheduling
    private let defaults: UserDefaults
    private(set) var status: NotificationStatus
    private var desiredEnabled: Bool
    private var operationGeneration = 0

    init(
        adapter: NotificationScheduling = UserNotificationAdapter(),
        defaults: UserDefaults = .standard
    ) {
        self.adapter = adapter
        self.defaults = defaults
        let enabled = defaults.bool(forKey: Key.isEnabled)
        status = NotificationStatus(
            isEnabled: enabled,
            isDesiredEnabled: enabled,
            message: enabled ? "通知已開啟" : "通知未開啟"
        )
        desiredEnabled = enabled
    }

    /// Permission is requested solely on the off-to-on transition.
    func setEnabled(_ enabled: Bool) async {
        guard enabled != desiredEnabled else {
            return
        }
        desiredEnabled = enabled
        operationGeneration += 1
        let generation = operationGeneration
        guard enabled else {
            disableNotifications(message: "通知未開啟")
            return
        }

        publish(NotificationStatus(
            isEnabled: false,
            isDesiredEnabled: true,
            message: "正在申請通知權限…"
        ))
        do {
            let granted = try await adapter.requestAuthorization()
            guard generation == operationGeneration, desiredEnabled else {
                return
            }
            guard granted else {
                disableNotifications(message: "通知權限遭拒，未開啟通知")
                return
            }
            defaults.set(true, forKey: Key.isEnabled)
            publish(NotificationStatus(
                isEnabled: true,
                isDesiredEnabled: true,
                message: "通知已開啟"
            ))
        } catch {
            guard generation == operationGeneration, desiredEnabled else {
                return
            }
            disableNotifications(message: "無法開啟通知：\(error.localizedDescription)")
        }
    }

    func deliver(_ event: PressureEvent) {
        guard status.isEnabled else {
            return
        }
        let generation = operationGeneration
        let topGroups = event.topGroups.prefix(3).map(\.name).joined(separator: "、")
        let title = "記憶體壓力：\(event.level == .critical ? "嚴重" : "警告")"
        let body = topGroups.isEmpty
            ? "請開啟 Memory Guard 檢視目前狀態。"
            : "主要程序：\(topGroups)"
        Task { [weak self] in
            guard let self else {
                return
            }
            do {
                try await adapter.schedule(title: title, body: body)
            } catch {
                guard generation == operationGeneration, desiredEnabled else {
                    return
                }
                disableNotifications(message: "通知傳送失敗：\(error.localizedDescription)")
            }
        }
    }

    private func disableNotifications(message: String) {
        desiredEnabled = false
        defaults.set(false, forKey: Key.isEnabled)
        publish(NotificationStatus(
            isEnabled: false,
            isDesiredEnabled: false,
            message: message
        ))
    }

    private func publish(_ status: NotificationStatus) {
        self.status = status
        onStatusChange?(status)
    }
}
