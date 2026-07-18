import MemoryGuardCore

struct ProcessOutlineNode: Equatable {
    let title: String
    let detail: String
    let process: ProcessSample?
    let target: TerminationTarget?
    let children: [ProcessOutlineNode]
}

enum ProcessOutlineBuilder {
    static func build(group: ProcessGroup) -> ProcessOutlineNode {
        let groupTarget = terminationTarget(for: group)
        let byParent = Dictionary(grouping: group.processes, by: \.parentPID)
        let pids = Set(group.processes.map(\.pid))
        var usedPIDs: Set<Int32> = []

        func buildNode(_ process: ProcessSample) -> ProcessOutlineNode? {
            guard usedPIDs.insert(process.pid).inserted else {
                return nil
            }
            let children = byParent[process.pid, default: []]
                .sorted { $0.pid < $1.pid }
                .compactMap(buildNode)
            return ProcessOutlineNode(
                title: "\(process.name)（PID \(process.pid)）",
                detail: process.footprintBytes.map(ByteFormatting.memory) ?? "無法讀取",
                process: process,
                target: terminationTarget(for: process, in: group, groupTarget: groupTarget),
                children: children
            )
        }

        let naturalRoots = group.processes
            .filter { !pids.contains($0.parentPID) }
            .sorted { $0.pid < $1.pid }
        var children = naturalRoots.compactMap(buildNode)
        for process in group.processes.sorted(by: { $0.pid < $1.pid }) where !usedPIDs.contains(process.pid) {
            if let node = buildNode(process) {
                children.append(node)
            }
        }

        return ProcessOutlineNode(
            title: groupName(group.identity),
            detail: ByteFormatting.memory(group.knownFootprintBytes),
            process: nil,
            target: groupTarget,
            children: children
        )
    }

    private static func terminationTarget(for group: ProcessGroup) -> TerminationTarget? {
        switch group.identity {
        case let .application(application):
            guard let root = group.processes.first(where: { $0.pid == application.pid }) else {
                return nil
            }
            return .application(expectedApplication: application, expectedRoot: root)
        case let .command(rootPID, _):
            guard let root = group.processes.first(where: { $0.pid == rootPID }) else {
                return nil
            }
            return .subtree(expectedRoot: root)
        }
    }

    private static func terminationTarget(
        for process: ProcessSample,
        in group: ProcessGroup,
        groupTarget: TerminationTarget?
    ) -> TerminationTarget? {
        switch group.identity {
        case .application:
            return groupTarget
        case .command:
            return .subtree(expectedRoot: process)
        }
    }

    private static func groupName(_ identity: ProcessGroupIdentity) -> String {
        switch identity {
        case let .application(application): return application.name
        case let .command(_, name): return name
        }
    }
}
