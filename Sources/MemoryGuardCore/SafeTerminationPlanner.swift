import Foundation

public enum SafeTerminationPlanner {
    public static func planSubtree(
        expectedRoot: ProcessSample,
        currentProcesses: [ProcessSample],
        currentPID: Int32,
        currentUID: UInt32
    ) -> TerminationPlan {
        let processByPID = Dictionary(
            currentProcesses.map { ($0.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard let currentRoot = processByPID[expectedRoot.pid] else {
            return TerminationPlan(
                eligibleLeafFirst: [],
                rejected: [
                    TerminationRejection(process: expectedRoot, reason: .missingProcess),
                ]
            )
        }
        guard
            let expectedStartTime = expectedRoot.startTime,
            let currentStartTime = currentRoot.startTime,
            expectedStartTime == currentStartTime
        else {
            return TerminationPlan(
                eligibleLeafFirst: [],
                rejected: [
                    TerminationRejection(process: currentRoot, reason: .startTimeMismatch),
                ]
            )
        }

        let childrenByParent = Dictionary(
            grouping: currentProcesses.filter { $0.pid != expectedRoot.pid },
            by: \.parentPID
        )
        let subtree = collectSubtree(root: currentRoot, childrenByParent: childrenByParent)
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
