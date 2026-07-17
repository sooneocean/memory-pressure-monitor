import Foundation
import MemoryGuardCore
import Testing

struct GroupGrowthTrackerTests {
    @Test func reportsPositiveAndNegativeGrowthFromFiveMinuteBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var tracker = GroupGrowthTracker()
        let growingBaseline = group(name: "growing", pid: 100, footprint: 1_000)
        let shrinkingBaseline = group(name: "shrinking", pid: 200, footprint: 2_000)

        _ = tracker.ingest(groups: [growingBaseline, shrinkingBaseline], at: origin)
        let result = tracker.ingest(
            groups: [
                group(name: "growing", pid: 100, footprint: 1_500),
                group(name: "shrinking", pid: 200, footprint: 1_250),
            ],
            at: origin.addingTimeInterval(300)
        )

        #expect(result[growingBaseline.identity] == .available(bytes: 500))
        #expect(result[shrinkingBaseline.identity] == .available(bytes: -750))
    }

    @Test func missingFiveMinuteBaselineIsUnavailable() {
        var tracker = GroupGrowthTracker()
        let current = group(name: "new", pid: 300, footprint: 500)

        let result = tracker.ingest(
            groups: [current],
            at: Date(timeIntervalSince1970: 1_000)
        )

        #expect(result[current.identity] == .unavailable)
    }

    @Test func restartedIdentityDoesNotReuseOldBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var tracker = GroupGrowthTracker()
        let original = group(name: "worker", pid: 400, footprint: 500, startTime: origin)
        let restarted = group(
            name: "worker",
            pid: 400,
            footprint: 900,
            startTime: origin.addingTimeInterval(20)
        )

        _ = tracker.ingest(groups: [original], at: origin)
        let result = tracker.ingest(groups: [restarted], at: origin.addingTimeInterval(300))

        #expect(result[restarted.identity] == .unavailable)
    }

    @Test func groupMissingFromAnIntermediateScanLosesItsBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var tracker = GroupGrowthTracker()
        let worker = group(name: "worker", pid: 500, footprint: 500)

        _ = tracker.ingest(groups: [worker], at: origin)
        _ = tracker.ingest(groups: [], at: origin.addingTimeInterval(60))
        let result = tracker.ingest(
            groups: [group(name: "worker", pid: 500, footprint: 900)],
            at: origin.addingTimeInterval(300)
        )

        #expect(result[worker.identity] == .unavailable)
    }

    @Test func staleScanCannotReplaceAValidBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var tracker = GroupGrowthTracker()
        let baseline = group(name: "worker", pid: 600, footprint: 500)

        _ = tracker.ingest(groups: [baseline], at: origin)
        _ = tracker.ingest(
            groups: [group(name: "worker", pid: 600, footprint: 9_999)],
            at: origin.addingTimeInterval(-1)
        )
        let result = tracker.ingest(
            groups: [group(name: "worker", pid: 600, footprint: 900)],
            at: origin.addingTimeInterval(300)
        )

        #expect(result[baseline.identity] == .available(bytes: 400))
    }

    @Test func missingRootStartTimeCannotProduceFalseZeroGrowth() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var tracker = GroupGrowthTracker()
        let unknown = group(name: "worker", pid: 700, footprint: 500, startTime: nil)

        _ = tracker.ingest(groups: [unknown], at: origin)
        let result = tracker.ingest(groups: [unknown], at: origin.addingTimeInterval(300))

        #expect(result[unknown.identity] == .unavailable)
    }

    private func group(
        name: String,
        pid: Int32,
        footprint: UInt64,
        startTime: Date? = Date(timeIntervalSince1970: 100)
    ) -> ProcessGroup {
        let process = ProcessSample(
            pid: pid,
            parentPID: 1,
            userID: 501,
            name: name,
            executablePath: "/opt/bin/\(name)",
            footprintBytes: footprint,
            startTime: startTime
        )
        return ProcessGroup(
            identity: .command(rootPID: pid, name: name),
            processes: [process],
            knownFootprintBytes: footprint,
            unavailableFootprintCount: 0
        )
    }
}
