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

    @Test func restoredCriticalCooldownSuppressesOneSecondAndPermitsFifteenMinutes() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var analyzer = PressureAnalyzer()
        analyzer.restoreCooldown(
            from: [event(at: origin, level: .critical)],
            at: origin
        )

        let suppressed = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(1), pressure: .critical),
            groups: []
        )
        let permitted = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(15 * 60), pressure: .critical),
            groups: []
        )

        #expect(suppressed.event == nil)
        #expect(permitted.event?.level == .critical)
    }

    @Test func restorationUsesLatestPerLevelAndMostRecentEmittedLevel() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var latestPerLevelAnalyzer = PressureAnalyzer()
        latestPerLevelAnalyzer.restoreCooldown(
            from: [
                event(at: origin.addingTimeInterval(600), level: .critical),
                event(at: origin, level: .critical),
            ],
            at: origin.addingTimeInterval(600)
        )

        let stillCoolingDown = latestPerLevelAnalyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(901), pressure: .critical),
            groups: []
        )
        #expect(stillCoolingDown.event == nil)

        var mostRecentLevelAnalyzer = PressureAnalyzer()
        mostRecentLevelAnalyzer.restoreCooldown(
            from: [
                event(at: origin.addingTimeInterval(600), level: .critical),
                event(at: origin.addingTimeInterval(700), level: .warning),
            ],
            at: origin.addingTimeInterval(700)
        )
        let escalation = mostRecentLevelAnalyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(701), pressure: .critical),
            groups: []
        )
        #expect(escalation.event?.level == .critical)
    }

    @Test func restorationIgnoresFutureEventsAndDoesNotRestoreWarningDurationOrBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var analyzer = PressureAnalyzer()
        analyzer.restoreCooldown(
            from: [
                event(at: origin.addingTimeInterval(60), level: .critical),
                event(at: origin, level: .warning, footprintGrowthBytes: 999),
            ],
            at: origin
        )

        let immediateCritical = analyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(1), pressure: .critical),
            groups: [group(name: "current", footprint: 100)]
        )

        #expect(immediateCritical.event?.level == .critical)
        #expect(immediateCritical.event?.footprintGrowthBytes == nil)

        var warningAnalyzer = PressureAnalyzer()
        warningAnalyzer.restoreCooldown(
            from: [event(at: origin, level: .warning)],
            at: origin
        )
        let immediateWarning = warningAnalyzer.ingest(
            snapshot: snapshot(at: origin.addingTimeInterval(61), pressure: .warning),
            groups: []
        )
        #expect(immediateWarning.event == nil)
    }

    @Test func restorationClearsExistingWarningDurationAndFootprintBaseline() {
        let origin = Date(timeIntervalSince1970: 1_000)
        var analyzer = PressureAnalyzer()
        _ = analyzer.ingest(
            snapshot: snapshot(at: origin, pressure: .normal),
            groups: [group(name: "baseline", footprint: 100)]
        )
        _ = analyzer.ingest(
            snapshot: snapshot(
                at: origin.addingTimeInterval(240),
                pressure: .warning
            ),
            groups: [group(name: "warning", footprint: 150)]
        )

        analyzer.restoreCooldown(
            from: [],
            at: origin.addingTimeInterval(300)
        )

        let restartedWarning = analyzer.ingest(
            snapshot: snapshot(
                at: origin.addingTimeInterval(300),
                pressure: .warning
            ),
            groups: [group(name: "restarted", footprint: 200)]
        )
        let critical = analyzer.ingest(
            snapshot: snapshot(
                at: origin.addingTimeInterval(301),
                pressure: .critical
            ),
            groups: [group(name: "current", footprint: 300)]
        )

        #expect(restartedWarning.event == nil)
        #expect(critical.event?.footprintGrowthBytes == nil)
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

    private func event(
        at timestamp: Date,
        level: MemoryPressureLevel,
        footprintGrowthBytes: Int64? = nil
    ) -> PressureEvent {
        PressureEvent(
            timestamp: timestamp,
            level: level,
            topGroups: [],
            footprintGrowthBytes: footprintGrowthBytes,
            activeBytes: 0,
            wiredBytes: 0,
            compressedBytes: 0,
            swapUsedBytes: 0
        )
    }
}
