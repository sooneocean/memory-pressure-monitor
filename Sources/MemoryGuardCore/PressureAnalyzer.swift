import Foundation

public struct PressureAnalyzer: Sendable {
    private static let warningDuration: TimeInterval = 60
    private static let cooldownDuration: TimeInterval = 15 * 60
    private static let growthBaselineDuration: TimeInterval = 5 * 60

    private var warningStartedAt: Date?
    private var lastAcceptedTimestamp: Date?
    private var lastEventAt: [MemoryPressureLevel: Date] = [:]
    private var lastEmittedLevel: MemoryPressureLevel?
    private var footprintHistory: [(timestamp: Date, footprintBytes: UInt64)] = []

    public init() {}

    public mutating func restoreCooldown(
        from events: [PressureEvent],
        at now: Date
    ) {
        warningStartedAt = nil
        lastAcceptedTimestamp = nil
        footprintHistory.removeAll()

        var latestByLevel: [MemoryPressureLevel: Date] = [:]
        var mostRecentEvent: PressureEvent?

        for event in events where event.timestamp <= now {
            if latestByLevel[event.level].map({ event.timestamp > $0 }) ?? true {
                latestByLevel[event.level] = event.timestamp
            }
            if mostRecentEvent.map({ event.timestamp >= $0.timestamp }) ?? true {
                mostRecentEvent = event
            }
        }

        lastEventAt = latestByLevel
        lastEmittedLevel = mostRecentEvent?.level
    }

    public mutating func ingest(
        snapshot: SystemMemorySnapshot,
        groups: [ProcessGroup]
    ) -> PressureDecision {
        let timestamp = snapshot.timestamp
        guard lastAcceptedTimestamp.map({ timestamp >= $0 }) ?? true else {
            return PressureDecision(event: nil)
        }
        lastAcceptedTimestamp = timestamp
        let footprintBytes = totalFootprint(of: groups)
        let event: PressureEvent?

        switch snapshot.pressure {
        case .warning:
            if warningStartedAt == nil {
                warningStartedAt = timestamp
            }
            if let warningStartedAt,
               timestamp.timeIntervalSince(warningStartedAt) >= Self.warningDuration,
               mayEmit(level: .warning, at: timestamp) {
                event = makeEvent(level: .warning, snapshot: snapshot, groups: groups, footprintBytes: footprintBytes)
            } else {
                event = nil
            }
        case .critical:
            warningStartedAt = nil
            if mayEmit(level: .critical, at: timestamp) {
                event = makeEvent(level: .critical, snapshot: snapshot, groups: groups, footprintBytes: footprintBytes)
            } else {
                event = nil
            }
        case .normal, .unknown:
            warningStartedAt = nil
            event = nil
        }

        footprintHistory.append((timestamp, footprintBytes))
        trimFootprintHistory(relativeTo: timestamp)
        return PressureDecision(event: event)
    }

    private mutating func mayEmit(level: MemoryPressureLevel, at timestamp: Date) -> Bool {
        if let lastEmittedLevel, severity(of: level) > severity(of: lastEmittedLevel) {
            lastEventAt[level] = timestamp
            self.lastEmittedLevel = level
            return true
        }
        guard let lastEvent = lastEventAt[level] else {
            lastEventAt[level] = timestamp
            lastEmittedLevel = level
            return true
        }
        guard timestamp.timeIntervalSince(lastEvent) >= Self.cooldownDuration else {
            return false
        }
        lastEventAt[level] = timestamp
        lastEmittedLevel = level
        return true
    }

    private func severity(of level: MemoryPressureLevel) -> Int {
        switch level {
        case .critical:
            return 2
        case .warning:
            return 1
        case .normal, .unknown:
            return 0
        }
    }

    private func makeEvent(
        level: MemoryPressureLevel,
        snapshot: SystemMemorySnapshot,
        groups: [ProcessGroup],
        footprintBytes: UInt64
    ) -> PressureEvent {
        let baseline = footprintHistory.last { entry in
            entry.timestamp <= snapshot.timestamp.addingTimeInterval(-Self.growthBaselineDuration)
        }
        return PressureEvent(
            timestamp: snapshot.timestamp,
            level: level,
            topGroups: groups
                .map { PressureEventGroup(name: groupName(for: $0), footprintBytes: $0.knownFootprintBytes) }
                .sorted { lhs, rhs in
                    if lhs.footprintBytes != rhs.footprintBytes {
                        return lhs.footprintBytes > rhs.footprintBytes
                    }
                    return lhs.name < rhs.name
                }
                .prefix(5)
                .map { $0 },
            footprintGrowthBytes: baseline.map { signedDifference(footprintBytes, $0.footprintBytes) },
            activeBytes: snapshot.activeBytes,
            wiredBytes: snapshot.wiredBytes,
            compressedBytes: snapshot.compressedBytes,
            swapUsedBytes: snapshot.swap.usedBytes
        )
    }

    private mutating func trimFootprintHistory(relativeTo timestamp: Date) {
        let earliestRelevantTimestamp = timestamp.addingTimeInterval(-Self.growthBaselineDuration)
        footprintHistory.removeAll { $0.timestamp < earliestRelevantTimestamp }
    }

    private func totalFootprint(of groups: [ProcessGroup]) -> UInt64 {
        groups.reduce(0) { total, group in
            let (sum, overflow) = total.addingReportingOverflow(group.knownFootprintBytes)
            return overflow ? .max : sum
        }
    }

    private func groupName(for group: ProcessGroup) -> String {
        switch group.identity {
        case let .application(application):
            return application.name
        case let .command(_, name):
            return name
        }
    }

    private func signedDifference(_ current: UInt64, _ baseline: UInt64) -> Int64 {
        if current >= baseline {
            let difference = current - baseline
            return difference > UInt64(Int64.max) ? Int64.max : Int64(difference)
        }
        let difference = baseline - current
        return difference > UInt64(Int64.max) ? Int64.min : -Int64(difference)
    }
}
