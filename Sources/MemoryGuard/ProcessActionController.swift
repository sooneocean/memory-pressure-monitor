import AppKit
import MemoryGuardCore

@MainActor
final class ProcessActionController {
    private let coordinator: MonitorCoordinator
    private let dispatcher: TerminationDispatcher

    init(
        coordinator: MonitorCoordinator,
        dispatcher: TerminationDispatcher = TerminationDispatcher()
    ) {
        self.coordinator = coordinator
        self.dispatcher = dispatcher
    }

    func confirmAndTerminate(target: TerminationTarget, from window: NSWindow?) {
        Task { [weak self, weak window] in
            guard let self else {
                return
            }
            await runConfirmedTermination(target: target, from: window)
        }
    }

    private func runConfirmedTermination(
        target: TerminationTarget,
        from window: NSWindow?
    ) async {
        guard let initial = await coordinator.validateTermination(target) else {
            showMessage(
                title: "無法重新讀取程序",
                detail: "沒有執行任何結束動作，請稍後再試。",
                from: window
            )
            return
        }
        guard initial.hasCompleteAffectedIdentities,
              !initial.plan.eligibleLeafFirst.isEmpty else {
            showMessage(
                title: "沒有可安全結束的程序",
                detail: validationDetail(initial),
                from: window
            )
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "確認結束程序？"
        alert.informativeText = validationDetail(initial)
        alert.addButton(withTitle: "結束")
        alert.addButton(withTitle: "取消")
        guard await response(for: alert, from: window) == .alertFirstButtonReturn else {
            return
        }

        guard let final = await coordinator.validateTermination(target) else {
            showRetry(from: window)
            return
        }
        guard final.hasCompleteAffectedIdentities,
              final.hasSameConfirmedIdentities(as: initial),
              final.plan.rejected == initial.plan.rejected,
              !final.plan.eligibleLeafFirst.isEmpty else {
            showRetry(from: window)
            return
        }

        let requestedIdentities = final.identitiesToVerifyAfterDispatch()
        let outcome = dispatcher.dispatch(target: final.target, plan: final.plan)

        try? await Task.sleep(nanoseconds: 3_000_000_000)
        guard let survivors = await coordinator.survivingProcesses(
            matching: requestedIdentities
        ) else {
            let presentation = TerminationResultFormatter.format(
                outcome: outcome,
                survivors: nil
            )
            showMessage(title: presentation.title, detail: presentation.detail, from: window)
            coordinator.refreshImmediately()
            return
        }
        let presentation = TerminationResultFormatter.format(
            outcome: outcome,
            survivors: survivors
        )
        showMessage(title: presentation.title, detail: presentation.detail, from: window)
        coordinator.refreshImmediately()
    }

    private func validationDetail(_ validation: TerminationValidation) -> String {
        let eligible = validation.plan.eligibleLeafFirst
            .map { "\($0.name)（PID \($0.pid)）" }
            .joined(separator: "\n")
        let rejected = validation.plan.rejected
            .map { "\($0.process.name)（PID \($0.process.pid)）：\(rejectionText($0.reason))" }
            .joined(separator: "\n")
        let affected = validation.affectedNames.joined(separator: "\n")
        return """
        目前記憶體：\(ByteFormatting.memory(validation.currentFootprintBytes))
        程序數：\(validation.currentProcessCount)

        目前群組：
        \(affected.isEmpty ? "無" : affected)

        可結束：
        \(eligible.isEmpty ? "無" : eligible)

        已拒絕：
        \(rejected.isEmpty ? "無" : rejected)
        """
    }

    private func rejectionText(_ reason: TerminationRejectionReason) -> String {
        switch reason {
        case .missingProcess:
            return "程序已不存在"
        case .protectedPID:
            return "受保護 PID"
        case .currentProcess:
            return "Memory Guard 本身"
        case .differentUser:
            return "不同使用者"
        case .protectedExecutable:
            return "系統程序"
        case .startTimeMismatch:
            return "程序身分已改變"
        case .identityMismatch:
            return "應用程式身分不符"
        }
    }

    private func showRetry(from window: NSWindow?) {
        showMessage(
            title: "程序清單已改變",
            detail: "安全驗證結果與確認視窗不同，沒有執行任何動作。請重新選擇後再試。",
            from: window
        )
    }

    private func showMessage(title: String, detail: String, from window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func response(for alert: NSAlert, from window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window {
            return await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { response in
                    continuation.resume(returning: response)
                }
            }
        }
        return alert.runModal()
    }
}
