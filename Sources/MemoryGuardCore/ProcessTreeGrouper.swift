import Foundation

public enum ProcessTreeGrouper {
    private static let maximumAncestorCount = 64

    public static func group(
        processes: [ProcessSample],
        applications: [ApplicationIdentity]
    ) -> [ProcessGroup] {
        let processByPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let applicationByPID = Dictionary(applications.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var grouped: [ProcessGroupIdentity: [ProcessSample]] = [:]

        for process in processes {
            let identity = identity(
                for: process,
                processByPID: processByPID,
                applicationByPID: applicationByPID
            )
            grouped[identity, default: []].append(process)
        }

        return grouped.map { identity, members in
            makeGroup(identity: identity, processes: members)
        }
        .sorted {
            if $0.knownFootprintBytes != $1.knownFootprintBytes {
                return $0.knownFootprintBytes > $1.knownFootprintBytes
            }
            return sortKey(for: $0.identity) < sortKey(for: $1.identity)
        }
    }

    private static func identity(
        for process: ProcessSample,
        processByPID: [Int32: ProcessSample],
        applicationByPID: [Int32: ApplicationIdentity]
    ) -> ProcessGroupIdentity {
        var current = process
        var visited: [Int32] = []
        var visitedSet: Set<Int32> = []

        for _ in 0..<maximumAncestorCount {
            guard visitedSet.insert(current.pid).inserted else {
                let cycleRootPID = visited.min() ?? process.pid
                let cycleRoot = processByPID[cycleRootPID] ?? process
                return .command(rootPID: cycleRoot.pid, name: normalizedExecutableName(for: cycleRoot))
            }
            visited.append(current.pid)

            if let application = applicationByPID[current.pid] {
                return .application(application)
            }

            guard
                let parent = processByPID[current.parentPID],
                parent.userID == process.userID
            else {
                return .command(rootPID: current.pid, name: normalizedExecutableName(for: current))
            }
            current = parent
        }

        let rootPID = visited.min() ?? process.pid
        let root = processByPID[rootPID] ?? process
        return .command(rootPID: root.pid, name: normalizedExecutableName(for: root))
    }

    private static func normalizedExecutableName(for process: ProcessSample) -> String {
        let pathName = URL(fileURLWithPath: process.executablePath).lastPathComponent
        let source = pathName.isEmpty ? process.name : pathName
        return source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func makeGroup(
        identity: ProcessGroupIdentity,
        processes: [ProcessSample]
    ) -> ProcessGroup {
        var knownFootprintBytes: UInt64 = 0
        var unavailableFootprintCount = 0

        for process in processes {
            guard let footprintBytes = process.footprintBytes else {
                unavailableFootprintCount += 1
                continue
            }
            let (sum, overflow) = knownFootprintBytes.addingReportingOverflow(footprintBytes)
            knownFootprintBytes = overflow ? .max : sum
        }

        return ProcessGroup(
            identity: identity,
            processes: processes.sorted { $0.pid < $1.pid },
            knownFootprintBytes: knownFootprintBytes,
            unavailableFootprintCount: unavailableFootprintCount
        )
    }

    private static func sortKey(for identity: ProcessGroupIdentity) -> String {
        switch identity {
        case let .application(application):
            return "application:\(application.pid)"
        case let .command(rootPID, name):
            return "command:\(rootPID):\(name)"
        }
    }
}
