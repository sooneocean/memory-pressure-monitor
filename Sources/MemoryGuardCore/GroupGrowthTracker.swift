import Foundation

public enum GroupGrowth: Equatable, Sendable {
    case available(bytes: Int64)
    case unavailable
}

public struct GroupGrowthTracker: Sendable {
    private static let baselineAge: TimeInterval = 5 * 60
    private static let retentionAge: TimeInterval = 10 * 60

    private struct Record: Sendable {
        let timestamp: Date
        let footprintBytes: UInt64
        let rootStartTime: Date
    }

    private var recordsByIdentity: [ProcessGroupIdentity: [Record]] = [:]
    private var lastAcceptedTimestamp: Date?

    public init() {}

    public mutating func ingest(
        groups: [ProcessGroup],
        at timestamp: Date
    ) -> [ProcessGroupIdentity: GroupGrowth] {
        guard lastAcceptedTimestamp.map({ timestamp >= $0 }) ?? true else {
            return Dictionary(uniqueKeysWithValues: groups.map { ($0.identity, .unavailable) })
        }
        lastAcceptedTimestamp = timestamp

        let currentIdentities = Set(groups.map(\.identity))
        recordsByIdentity = recordsByIdentity.filter { currentIdentities.contains($0.key) }

        var growthByIdentity: [ProcessGroupIdentity: GroupGrowth] = [:]
        for group in groups {
            guard let rootStartTime = rootStartTime(for: group) else {
                recordsByIdentity[group.identity] = []
                growthByIdentity[group.identity] = .unavailable
                continue
            }

            var records = recordsByIdentity[group.identity, default: []]
            if let latest = records.last, latest.rootStartTime != rootStartTime {
                records.removeAll()
            }

            let cutoff = timestamp.addingTimeInterval(-Self.baselineAge)
            let baseline = records.last {
                $0.timestamp <= cutoff && $0.rootStartTime == rootStartTime
            }
            growthByIdentity[group.identity] = baseline.map {
                .available(bytes: signedDifference(group.knownFootprintBytes, $0.footprintBytes))
            } ?? .unavailable

            records.append(
                Record(
                    timestamp: timestamp,
                    footprintBytes: group.knownFootprintBytes,
                    rootStartTime: rootStartTime
                )
            )
            let oldestRetained = timestamp.addingTimeInterval(-Self.retentionAge)
            records.removeAll { $0.timestamp < oldestRetained }
            recordsByIdentity[group.identity] = records
        }
        return growthByIdentity
    }

    private func rootStartTime(for group: ProcessGroup) -> Date? {
        let rootPID: Int32
        switch group.identity {
        case let .application(application):
            rootPID = application.pid
        case let .command(pid, _):
            rootPID = pid
        }
        return group.processes.first { $0.pid == rootPID }?.startTime
    }

    private func signedDifference(_ current: UInt64, _ baseline: UInt64) -> Int64 {
        if current >= baseline {
            let difference = current - baseline
            return difference > UInt64(Int64.max) ? .max : Int64(difference)
        }
        let difference = baseline - current
        return difference > UInt64(Int64.max) ? .min : -Int64(difference)
    }
}
