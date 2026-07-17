import Foundation

public enum SafeTerminationPlanner {
    public static func planApplication(
        expectedApplication: ApplicationIdentity,
        expectedRoot: ProcessSample,
        currentProcesses: [ProcessSample],
        currentPID: Int32,
        currentUID: UInt32
    ) -> TerminationPlan {
        guard expectedApplication.pid == expectedRoot.pid else {
            return rejectedPlan(process: expectedRoot, reason: .identityMismatch)
        }

        switch validateCurrentRoot(expectedRoot: expectedRoot, currentProcesses: currentProcesses) {
        case let .rejected(rejection):
            return TerminationPlan(eligibleLeafFirst: [], rejected: [rejection])
        case let .eligible(root):
            if let reason = rejectionReason(for: root, currentPID: currentPID, currentUID: currentUID) {
                return rejectedPlan(process: root, reason: reason)
            }
            return TerminationPlan(eligibleLeafFirst: [root], rejected: [])
        }
    }

    public static func planSubtree(
        expectedRoot: ProcessSample,
        currentProcesses: [ProcessSample],
        currentPID: Int32,
        currentUID: UInt32
    ) -> TerminationPlan {
        let root: ProcessSample
        switch validateCurrentRoot(expectedRoot: expectedRoot, currentProcesses: currentProcesses) {
        case let .rejected(rejection):
            return TerminationPlan(eligibleLeafFirst: [], rejected: [rejection])
        case let .eligible(validatedRoot):
            root = validatedRoot
        }

        let childrenByParent = Dictionary(
            grouping: currentProcesses.filter { $0.pid != expectedRoot.pid },
            by: \.parentPID
        )
        let subtree = collectSubtree(root: root, childrenByParent: childrenByParent)
        var eligible: [(process: ProcessSample, depth: Int)] = []
        var rejected: [TerminationRejection] = []

        for member in subtree {
            if let reason = rejectionReason(
                for: member.process,
                currentPID: currentPID,
                currentUID: currentUID
            ) {
                rejected.append(TerminationRejection(process: member.process, reason: reason))
            } else {
                eligible.append(member)
            }
        }

        eligible.sort {
            if $0.depth != $1.depth {
                return $0.depth > $1.depth
            }
            return $0.process.pid < $1.process.pid
        }

        return TerminationPlan(
            eligibleLeafFirst: eligible.map(\.process),
            rejected: rejected
        )
    }

    private enum RootValidation {
        case eligible(ProcessSample)
        case rejected(TerminationRejection)
    }

    private static func validateCurrentRoot(
        expectedRoot: ProcessSample,
        currentProcesses: [ProcessSample]
    ) -> RootValidation {
        let processByPID = Dictionary(
            currentProcesses.map { ($0.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard let root = processByPID[expectedRoot.pid] else {
            return .rejected(TerminationRejection(process: expectedRoot, reason: .missingProcess))
        }
        guard root.userID == expectedRoot.userID else {
            return .rejected(TerminationRejection(process: root, reason: .identityMismatch))
        }
        guard
            let expectedStartTime = expectedRoot.startTime,
            let currentStartTime = root.startTime,
            expectedStartTime == currentStartTime
        else {
            return .rejected(TerminationRejection(process: root, reason: .startTimeMismatch))
        }
        return .eligible(root)
    }

    private static func rejectedPlan(
        process: ProcessSample,
        reason: TerminationRejectionReason
    ) -> TerminationPlan {
        TerminationPlan(
            eligibleLeafFirst: [],
            rejected: [TerminationRejection(process: process, reason: reason)]
        )
    }

    private static func collectSubtree(
        root: ProcessSample,
        childrenByParent: [Int32: [ProcessSample]]
    ) -> [(process: ProcessSample, depth: Int)] {
        var collected: [(process: ProcessSample, depth: Int)] = []
        var pending: [(process: ProcessSample, depth: Int)] = [(root, 0)]
        var visited: Set<Int32> = []

        while let next = pending.popLast() {
            guard visited.insert(next.process.pid).inserted else {
                continue
            }
            collected.append(next)

            let children = childrenByParent[next.process.pid, default: []]
                .sorted { $0.pid > $1.pid }
            pending.append(contentsOf: children.map { ($0, next.depth + 1) })
        }

        return collected
    }

    private static func rejectionReason(
        for process: ProcessSample,
        currentPID: Int32,
        currentUID: UInt32
    ) -> TerminationRejectionReason? {
        if process.pid == 0 || process.pid == 1 {
            return .protectedPID
        }
        if process.pid == currentPID {
            return .currentProcess
        }
        if process.userID != currentUID {
            return .differentUser
        }
        if process.executablePath.hasPrefix("/System/")
            || process.executablePath.hasPrefix("/usr/libexec/")
        {
            return .protectedExecutable
        }
        return nil
    }
}
