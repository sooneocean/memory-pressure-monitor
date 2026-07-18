import Foundation
import MemoryGuardCore
import Testing

struct MonitoringPolicyTests {
    @Test func dashboardVisibilitySelectsGlobalCadence() {
        #expect(MonitoringPolicy.cadence(isDashboardVisible: false) == SamplingCadence(systemInterval: 5, processInterval: 15))
        #expect(MonitoringPolicy.cadence(isDashboardVisible: true) == SamplingCadence(systemInterval: 1, processInterval: 3))
    }

    @Test func minuteDeduplicatorUsesWallClockMinute() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)!
        var deduplicator = WallClockMinuteDeduplicator(calendar: calendar)
        let first = Date(timeIntervalSince1970: 960)

        let recordsFirst = deduplicator.shouldRecord(at: first)
        let recordsSameMinute = deduplicator.shouldRecord(at: first.addingTimeInterval(20))
        let recordsNextMinute = deduplicator.shouldRecord(at: first.addingTimeInterval(60))

        #expect(recordsFirst)
        #expect(!recordsSameMinute)
        #expect(recordsNextMinute)
    }

    @Test func latestLoadedPointSeedsSameMinuteSuppressionAndNextMinuteAcceptance() {
        let recordedAt = Date(timeIntervalSince1970: 960)
        let bootstrapNow = recordedAt.addingTimeInterval(10)
        var deduplicator = WallClockMinuteDeduplicator(
            seedTimestamp: recordedAt,
            now: bootstrapNow,
            calendar: utcCalendar()
        )

        let recordsSameMinute = deduplicator.shouldRecord(
            at: recordedAt.addingTimeInterval(20)
        )
        let recordsNextMinute = deduplicator.shouldRecord(
            at: recordedAt.addingTimeInterval(60)
        )

        #expect(!recordsSameMinute)
        #expect(recordsNextMinute)
    }

    @Test func futureLoadedPointDoesNotPoisonMinuteDeduplication() {
        let bootstrapNow = Date(timeIntervalSince1970: 960)
        var deduplicator = WallClockMinuteDeduplicator(
            seedTimestamp: bootstrapNow.addingTimeInterval(60),
            now: bootstrapNow,
            calendar: utcCalendar()
        )

        let recordsBootstrapMinute = deduplicator.shouldRecord(at: bootstrapNow)

        #expect(recordsBootstrapMinute)
    }

    @Test func dailyGateRunsInitiallyAndOnlyOncePerWallClockDay() {
        let firstDay = Date(timeIntervalSince1970: 86_400)
        var gate = WallClockDailyGate(calendar: utcCalendar())

        let runsInitially = gate.shouldRun(at: firstDay)
        let runsAgainSameDay = gate.shouldRun(at: firstDay.addingTimeInterval(60))
        let runsNextDay = gate.shouldRun(at: firstDay.addingTimeInterval(86_400))
        let runsAgainNextDay = gate.shouldRun(
            at: firstDay.addingTimeInterval(86_460)
        )

        #expect(runsInitially)
        #expect(!runsAgainSameDay)
        #expect(runsNextDay)
        #expect(!runsAgainNextDay)
    }

    @Test func staleWallClockSampleCannotMoveDeduplicationBackwards() {
        var deduplicator = WallClockMinuteDeduplicator(calendar: utcCalendar())
        let first = Date(timeIntervalSince1970: 1_000)

        let recordsFirst = deduplicator.shouldRecord(at: first)
        let recordsStale = deduplicator.shouldRecord(at: first.addingTimeInterval(-60))
        let recordsNextMinute = deduplicator.shouldRecord(at: first.addingTimeInterval(60))

        #expect(recordsFirst)
        #expect(!recordsStale)
        #expect(recordsNextMinute)
    }

    @Test func failurePreservesLastValidValueAndMarksItStale() {
        var retained = LastValidValue<Int>()

        #expect(retained.value == nil)
        #expect(retained.isStale)
        retained.accept(42)
        #expect(retained.value == 42)
        #expect(!retained.isStale)
        retained.markFailure()
        #expect(retained.value == 42)
        #expect(retained.isStale)
    }

    @Test func successfulEmptyCollectionReplacesPreviousValue() {
        var retained = LastValidValue<[Int]>()
        retained.accept([1, 2])
        retained.accept([])

        #expect(retained.value == [])
        #expect(!retained.isStale)
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
