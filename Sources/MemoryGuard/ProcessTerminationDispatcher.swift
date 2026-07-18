import AppKit
import Darwin
import MemoryGuardCore

protocol SignalSending {
    func sendSIGTERM(to process: ProcessSample) -> Bool
}

protocol ApplicationTerminating {
    func terminate(_ application: ApplicationIdentity) -> Bool
}

struct DarwinSignalSender: SignalSending {
    func sendSIGTERM(to process: ProcessSample) -> Bool {
        Darwin.kill(process.pid, SIGTERM) == 0
    }
}

struct RunningApplicationTerminator: ApplicationTerminating {
    func terminate(_ expected: ApplicationIdentity) -> Bool {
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
}

struct TerminationDispatchOutcome: Equatable {
    let attemptedProcesses: [ProcessSample]
    let failedProcesses: [ProcessSample]
}

struct TerminationDispatcher {
    private let signalSender: any SignalSending
    private let applicationTerminator: any ApplicationTerminating

    init(
        signalSender: any SignalSending = DarwinSignalSender(),
        applicationTerminator: any ApplicationTerminating = RunningApplicationTerminator()
    ) {
        self.signalSender = signalSender
        self.applicationTerminator = applicationTerminator
    }

    func dispatch(
        target: TerminationTarget,
        plan: TerminationPlan
    ) -> TerminationDispatchOutcome {
        switch target {
        case let .application(expectedApplication, expectedRoot):
            let succeeded = applicationTerminator.terminate(expectedApplication)
            return TerminationDispatchOutcome(
                attemptedProcesses: [expectedRoot],
                failedProcesses: succeeded ? [] : [expectedRoot]
            )
        case .subtree:
            let attempted = plan.eligibleLeafFirst
            let failed = attempted.filter { !signalSender.sendSIGTERM(to: $0) }
            return TerminationDispatchOutcome(
                attemptedProcesses: attempted,
                failedProcesses: failed
            )
        }
    }
}

struct TerminationResultPresentation: Equatable {
    let title: String
    let detail: String
}

enum TerminationResultFormatter {
    static func format(
        outcome: TerminationDispatchOutcome,
        survivors: [ProcessSample]?
    ) -> TerminationResultPresentation {
        guard let survivors else {
            return TerminationResultPresentation(
                title: "無法確認程序狀態",
                detail: [
                    failedSection(outcome.failedProcesses),
                    "已嘗試送出正常結束要求，但無法重新讀取程序，因此不能確認結果。",
                ]
                .compactMap { $0 }
                .joined(separator: "\n\n")
            )
        }

        if !survivors.isEmpty {
            return TerminationResultPresentation(
                title: "仍有程序存活",
                detail: [
                    "仍在執行：\n\(processList(survivors))",
                    failedSection(outcome.failedProcesses),
                    "Memory Guard 不會改用強制結束。",
                ]
                .compactMap { $0 }
                .joined(separator: "\n\n")
            )
        }

        if !outcome.failedProcesses.isEmpty {
            return TerminationResultPresentation(
                title: "部分正常結束要求未送出",
                detail: [
                    failedSection(outcome.failedProcesses),
                    "沒有偵測到仍在執行的已確認程序，但部分正常結束要求未能送出。",
                    "Memory Guard 不會改用強制結束。",
                ]
                .compactMap { $0 }
                .joined(separator: "\n\n")
            )
        }

        return TerminationResultPresentation(
            title: "程序已結束",
            detail: "所有已確認的程序都已正常退出。"
        )
    }

    private static func failedSection(_ processes: [ProcessSample]) -> String? {
        guard !processes.isEmpty else {
            return nil
        }
        return "未能送出正常結束要求：\n\(processList(processes))"
    }

    private static func processList(_ processes: [ProcessSample]) -> String {
        processes
            .map { "\($0.name)（PID \($0.pid)）" }
            .joined(separator: "\n")
    }
}
