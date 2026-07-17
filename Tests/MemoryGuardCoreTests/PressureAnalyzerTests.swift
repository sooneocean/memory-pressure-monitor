import Foundation
import MemoryGuardCore
import Testing

struct PressureAnalyzerTests {
    @Test func warningRequiresSixtySecondsOfElapsedTime() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        #expect(analyzer.ingest(snapshot: snapshot(at: origin, pressure: .warning), groups: []).event == nil)
        #expect(analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(59), pressure: .warning), groups: []).event == nil)

        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(60), pressure: .warning),
            groups: []
        )
        #expect(decision.event?.level == .warning)
    }

    @Test func equalLevelEventsObserveFifteenMinuteCooldown() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        _ = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .warning), groups: [])
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(60), pressure: .warning), groups: [])

        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(61), pressure: .warning),
            groups: []
        )
        #expect(decision.event == nil)
    }

    @Test func criticalEmitsImmediatelyAndEscalationBypassesCooldown() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        let critical = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .critical), groups: [])
        #expect(critical.event?.level == .critical)

        var escalatingAnalyzer = PressureAnalyzer()
        _ = escalatingAnalyzer.ingest(snapshot: snapshot(at: origin, pressure: .warning), groups: [])
        _ = escalatingAnalyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(60), pressure: .warning), groups: [])
        let escalation = escalatingAnalyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(61), pressure: .critical),
            groups: []
        )
        #expect(escalation.event?.level == .critical)
    }

    @Test func escalationBypassesAnEarlierCriticalCooldownAfterAnInterveningWarning() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        #expect(analyzer.ingest(snapshot: snapshot(at: origin, pressure: .critical), groups: []).event?.level == .critical)
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(1), pressure: .normal), groups: [])
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(2), pressure: .warning), groups: [])
        #expect(analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(62), pressure: .warning), groups: []).event?.level == .warning)

        let escalation = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(63), pressure: .critical),
            groups: []
        )
        #expect(escalation.event?.level == .critical)
    }

    @Test func eventCapturesLargestFiveGroupsAndFiveMinuteGrowthWhenBaselineExists() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)
        let baselineGroups = [group(name: "baseline", footprint: 100)]
        let currentGroups = (1...6).map { group(name: "group-\($0)", footprint: UInt64($0 * 100)) }

        _ = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .normal), groups: baselineGroups)
        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(300), pressure: .critical),
            groups: currentGroups
        )

        #expect(decision.event?.topGroups.count == 5)
        #expect(decision.event?.topGroups.map(\.footprintBytes) == [600, 500, 400, 300, 200])
        #expect(decision.event?.footprintGrowthBytes == 2_000)
        #expect(decision.event?.activeBytes == 200)
        #expect(decision.event?.wiredBytes == 400)
        #expect(decision.event?.compressedBytes == 500)
        #expect(decision.event?.swapUsedBytes == 100)
    }

    @Test func eventLeavesGrowthUnknownWithoutFiveMinuteBaseline() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin, pressure: .critical),
            groups: [group(name: "only", footprint: 100)]
        )

        #expect(decision.event?.footprintGrowthBytes == nil)
    }

    @Test func staleBaselineCannotReplaceNewerFiveMinuteBaseline() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        _ = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .normal), groups: [group(name: "old", footprint: 100)])
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(300), pressure: .normal), groups: [group(name: "new", footprint: 200)])
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(100), pressure: .normal), groups: [group(name: "stale", footprint: 999)])

        let event = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(600), pressure: .critical),
            groups: [group(name: "current", footprint: 300)]
        ).event
        #expect(event?.footprintGrowthBytes == 100)
    }

    @Test func staleNormalCannotResetSustainedWarning() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        _ = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .warning), groups: [])
        _ = analyzer.ingest(snapshot: snapshot(at: origin.addingTimeInterval(-1), pressure: .normal), groups: [])

        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(60), pressure: .warning),
            groups: []
        )
        #expect(decision.event?.level == .warning)
    }

    @Test func staleCriticalDoesNotEmitEvent() {
        var analyzer = PressureAnalyzer()
        let origin = Date(timeIntervalSince1970: 1_000)

        _ = analyzer.ingest(snapshot: snapshot(at: origin, pressure: .normal), groups: [])
        let decision = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(-1), pressure: .critical),
            groups: []
        )
        #expect(decision.event == nil)
    }

    private func snapshot(at timestamp: Date, pressure: MemoryPressureLevel) -> SystemMemorySnapshot {
        SystemMemorySnapshot(
            timestamp: timestamp,
            totalBytes: 1_000,
            pageSize: 4_096,
            freeBytes: 100,
            activeBytes: 200,
            inactiveBytes: 300,
            wiredBytes: 400,
            compressedBytes: 500,
            purgeableBytes: 0,
            fileBackedBytes: 0,
            swap: .init(totalBytes: 1_000, usedBytes: 100),
            pressure: pressure
        )
    }

    private func group(name: String, footprint: UInt64) -> ProcessGroup {
        ProcessGroup(
            identity: .command(rootPID: Int32(footprint), name: name),
            processes: [],
            knownFootprintBytes: footprint,
            unavailableFootprintCount: 0
        )
    }
}
