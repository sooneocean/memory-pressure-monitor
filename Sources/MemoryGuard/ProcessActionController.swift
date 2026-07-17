import AppKit
import Darwin
import MemoryGuardCore

@MainActor
final class ProcessActionController {
    private struct DispatchOutcome {
        let sentAnyRequest: Bool
        let failedNames: [String]
    }

    private let coordinator: MonitorCoordinator

    init(coordinator: MonitorCoordinator) {
        self.coordinator = coordinator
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
        guard !initial.plan.eligibleLeafFirst.isEmpty else {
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
        guard final.eligibleIdentities == initial.eligibleIdentities,
              final.plan.rejected == initial.plan.rejected,
              !final.plan.eligibleLeafFirst.isEmpty else {
            showRetry(from: window)
            return
        }

        let requestedIdentities = final.eligibleIdentities
        let outcome: DispatchOutcome
        switch final.target {
        case let .application(expectedApplication, _):
            outcome = DispatchOutcome(
                sentAnyRequest: terminateApplication(expectedApplication),
                failedNames: []
            )
        case .subtree:
            outcome = terminateSubtree(final.plan.eligibleLeafFirst)
        }

        guard outcome.sentAnyRequest else {
            showMessage(
                title: "無法送出結束要求",
                detail: "系統拒絕了正常結束要求；Memory Guard 不會強制結束程序。",
                from: window
            )
            return
        }

        do {
            try await Task.sleep(nanoseconds: 3_000_000_000)
        } catch {
            return
        }
        guard let survivors = await coordinator.survivingProcesses(
            matching: requestedIdentities
        ) else {
            showMessage(
                title: "已送出結束要求",
                detail: "但無法重新讀取程序，因此不能確認結果。",
                from: window
            )
            return
        }
        let dispatchWarning = outcome.failedNames.isEmpty
            ? ""
            : "\n\n未能送出正常結束要求：\(outcome.failedNames.joined(separator: "、"))"
        if survivors.isEmpty {
            showMessage(
                title: "程序已結束",
                detail: "所有已確認的程序都已正常退出。\(dispatchWarning)",
                from: window
            )
        } else {
            let names = survivors.map { "\($0.name)（PID \($0.pid)）" }.joined(separator: "\n")
            showMessage(
                title: "仍有程序存活",
                detail: "\(names)\(dispatchWarning)\n\nMemory Guard 不會改用強制結束。",
                from: window
            )
        }
        coordinator.refreshImmediately()
    }

    private func terminateApplication(_ expected: ApplicationIdentity) -> Bool {
        guard
            let application = NSRunningApplication(processIdentifier: expected.pid),
            !application.isTerminated
        else {
            return false
        }
        if let bundleIdentifier = expected.bundleIdentifier,
           application.bundleIdentifier != bundleIdentifier {
            return false
        }
        return application.terminate()
    }

    private func terminateSubtree(_ processes: [ProcessSample]) -> DispatchOutcome {
        var sentAnyRequest = false
        var failedNames: [String] = []
        for process in processes {
            if Darwin.kill(process.pid, SIGTERM) == 0 {
                sentAnyRequest = true
            } else {
                failedNames.append("\(process.name)（PID \(process.pid)）")
            }
        }
        return DispatchOutcome(
            sentAnyRequest: sentAnyRequest,
            failedNames: failedNames.sorted()
        )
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
