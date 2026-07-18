import Foundation
import MemoryGuardCore
import Testing
@testable import MemoryGuard

struct MonitorWorkerTests {
    @Test func bootstrapSeedsLatestLoadedPointForMinuteDeduplication() async {
        let origin = Date(timeIntervalSince1970: 86_400)
        let store = FakeHistoryStore(
            records: [.point(point(at: origin))]
        )
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: origin.addingTimeInterval(10))
        _ = await worker.sampleProcesses(
            applications: [],
            at: origin.addingTimeInterval(10)
        )
        _ = await worker.sampleSystem(at: origin.addingTimeInterval(20))
        _ = await worker.sampleSystem(at: origin.addingTimeInterval(60))

        #expect(appendedPointTimestamps(in: store) == [
            origin.addingTimeInterval(60),
        ])
    }

    @Test func futureLoadedPointDoesNotPoisonWorkerMinuteGate() async {
        let now = Date(timeIntervalSince1970: 86_400)
        let store = FakeHistoryStore(
            records: [.point(point(at: now.addingTimeInterval(60)))]
        )
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: now)
        _ = await worker.sampleProcesses(applications: [], at: now)
        _ = await worker.sampleSystem(at: now)

        #expect(appendedPointTimestamps(in: store) == [now])
    }

    @Test func bootstrapRestoresAnalyzerCooldownIntoWorkerDecisions() async {
        let origin = Date(timeIntervalSince1970: 86_400)
        let store = FakeHistoryStore(
            records: [.event(event(at: origin, level: .critical))]
        )
        let worker = makeWorker(
            pressure: .critical,
            historyStore: store
        )

        _ = await worker.bootstrap(at: origin)
        _ = await worker.sampleProcesses(applications: [], at: origin)
        let suppressed = await worker.sampleSystem(
            at: origin.addingTimeInterval(1)
        )
        let permitted = await worker.sampleSystem(
            at: origin.addingTimeInterval(15 * 60)
        )

        #expect(suppressed.newEvent == nil)
        #expect(permitted.newEvent?.level == .critical)
        #expect(appendedEventTimestamps(in: store) == [
            origin.addingTimeInterval(15 * 60),
        ])
    }

    @Test func bootstrapLoadsStateAndPerformsInitialPrune() async {
        let now = Date(timeIntervalSince1970: 3 * 86_400)
        let loadedPoint = point(at: now.addingTimeInterval(-60))
        let store = FakeHistoryStore(records: [.point(loadedPoint)])
        let worker = makeWorker(historyStore: store)

        let result = await worker.bootstrap(at: now)

        #expect(result.presentation.viewState.history == [loadedPoint])
        #expect(store.recordedLoadCutoffs() == [
            now.addingTimeInterval(-24 * 60 * 60),
        ])
        #expect(store.recordedPruneCutoffs() == [
            now.addingTimeInterval(-48 * 60 * 60),
        ])
    }

    @Test func coherentSamplingPrunesOnlyOncePerNewWallClockDay() async {
        let firstDay = Date(timeIntervalSince1970: 3 * 86_400 + 3_600)
        let secondDay = firstDay.addingTimeInterval(24 * 60 * 60)
        let store = FakeHistoryStore()
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: firstDay)
        _ = await worker.sampleProcesses(applications: [], at: firstDay)
        _ = await worker.sampleSystem(at: firstDay.addingTimeInterval(60))
        _ = await worker.sampleSystem(at: firstDay.addingTimeInterval(120))
        _ = await worker.sampleSystem(at: secondDay)
        _ = await worker.sampleSystem(at: secondDay.addingTimeInterval(60))

        #expect(store.recordedPruneCutoffs() == [
            firstDay.addingTimeInterval(-48 * 60 * 60),
            secondDay.addingTimeInterval(-48 * 60 * 60),
        ])
        #expect(appendedPointTimestamps(in: store) == [
            firstDay.addingTimeInterval(60),
            firstDay.addingTimeInterval(120),
            secondDay,
            secondDay.addingTimeInterval(60),
        ])
    }

    @Test func bootstrapPruneFailureKeepsLoadedHistoryAndExposesError() async {
        let now = Date(timeIntervalSince1970: 3 * 86_400)
        let loadedPoint = point(at: now.addingTimeInterval(-60))
        let loadedEvent = event(
            at: now.addingTimeInterval(-30),
            level: .warning
        )
        let store = FakeHistoryStore(
            records: [.point(loadedPoint), .event(loadedEvent)],
            pruneFailureAttempts: [1]
        )
        let worker = makeWorker(historyStore: store)

        let result = await worker.bootstrap(at: now)

        #expect(result.presentation.viewState.history == [loadedPoint])
        #expect(result.presentation.viewState.events == [loadedEvent])
        #expect(
            result.presentation.viewState.freshnessText
                .contains("無法清理歷史資料：測試清理失敗")
        )
        #expect(store.recordedPruneCutoffs() == [
            now.addingTimeInterval(-48 * 60 * 60),
        ])
    }

    @Test func pruneFailurePreservesFreshSnapshotAndExposesHistoryError() async {
        let firstDay = Date(timeIntervalSince1970: 3 * 86_400 + 3_600)
        let secondDay = firstDay.addingTimeInterval(24 * 60 * 60)
        let store = FakeHistoryStore(pruneFailureAttempts: [2])
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: firstDay)
        _ = await worker.sampleProcesses(applications: [], at: firstDay)
        _ = await worker.sampleSystem(at: firstDay.addingTimeInterval(60))
        let failedPrune = await worker.sampleSystem(at: secondDay)
        let laterSameDay = await worker.sampleSystem(
            at: secondDay.addingTimeInterval(60)
        )

        #expect(failedPrune.presentation.snapshot?.timestamp == secondDay)
        #expect(failedPrune.presentation.groups == [])
        #expect(
            failedPrune.presentation.viewState.freshnessText
                .contains("資料為最新")
        )
        #expect(
            failedPrune.presentation.viewState.freshnessText
                .contains("無法清理歷史資料：測試清理失敗")
        )
        #expect(
            laterSameDay.presentation.viewState.freshnessText
                .contains("無法清理歷史資料：測試清理失敗")
        )
        #expect(store.recordedPruneCutoffs() == [
            firstDay.addingTimeInterval(-48 * 60 * 60),
            secondDay.addingTimeInterval(-48 * 60 * 60),
        ])
        #expect(appendedPointTimestamps(in: store) == [
            firstDay.addingTimeInterval(60),
            secondDay,
            secondDay.addingTimeInterval(60),
        ])
    }

    @Test func successfulAppendCannotEraseEarlierPruneFailureAfterAppendFailure() async {
        let firstDay = Date(timeIntervalSince1970: 3 * 86_400 + 3_600)
        let store = FakeHistoryStore(
            appendFailureAttempts: [1],
            pruneFailureAttempts: [1]
        )
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: firstDay)
        _ = await worker.sampleProcesses(applications: [], at: firstDay)
        _ = await worker.sampleSystem(at: firstDay.addingTimeInterval(60))
        let appendRecovered = await worker.sampleSystem(
            at: firstDay.addingTimeInterval(120)
        )

        #expect(
            appendRecovered.presentation.viewState.freshnessText
                == "資料為最新 · 無法清理歷史資料：測試清理失敗"
        )
        #expect(store.recordedPruneCutoffs() == [
            firstDay.addingTimeInterval(-48 * 60 * 60),
        ])
        #expect(appendedPointTimestamps(in: store) == [
            firstDay.addingTimeInterval(120),
        ])
    }

    @Test func bootstrapShowsLoadAndPruneFailuresTogetherInFixedOrder() async {
        let now = Date(timeIntervalSince1970: 3 * 86_400)
        let store = FakeHistoryStore(
            loadFailureAttempts: [1],
            pruneFailureAttempts: [1]
        )
        let worker = makeWorker(historyStore: store)

        let result = await worker.bootstrap(at: now)

        #expect(
            result.presentation.viewState.freshnessText
                == "資料可能已過期 · 無法讀取歷史資料：測試讀取失敗"
                    + " · 無法清理歷史資料：測試清理失敗"
        )
        #expect(result.presentation.viewState.history.isEmpty)
        #expect(result.presentation.viewState.events.isEmpty)
        #expect(store.recordedLoadCutoffs() == [
            now.addingTimeInterval(-24 * 60 * 60),
        ])
        #expect(store.recordedPruneCutoffs() == [
            now.addingTimeInterval(-48 * 60 * 60),
        ])
    }

    @Test func sampleShowsAppendAndPruneFailuresTogetherInFixedOrder() async {
        let firstDay = Date(timeIntervalSince1970: 3 * 86_400 + 3_600)
        let secondDay = firstDay.addingTimeInterval(24 * 60 * 60)
        let store = FakeHistoryStore(
            appendFailureAttempts: [1],
            pruneFailureAttempts: [2]
        )
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: firstDay)
        _ = await worker.sampleProcesses(applications: [], at: firstDay)
        let result = await worker.sampleSystem(at: secondDay)

        #expect(
            result.presentation.viewState.freshnessText
                == "資料為最新 · 無法寫入歷史資料：測試寫入失敗"
                    + " · 無法清理歷史資料：測試清理失敗"
        )
        #expect(result.presentation.snapshot?.timestamp == secondDay)
        #expect(store.appendedRecords().isEmpty)
        #expect(store.recordedPruneCutoffs() == [
            firstDay.addingTimeInterval(-48 * 60 * 60),
            secondDay.addingTimeInterval(-48 * 60 * 60),
        ])
    }

    @Test func nextDayPruneSuccessClearsOnlyPruneFailure() async {
        let firstDay = Date(timeIntervalSince1970: 3 * 86_400 + 3_600)
        let secondDay = firstDay.addingTimeInterval(24 * 60 * 60)
        let store = FakeHistoryStore(
            loadFailureAttempts: [1],
            appendFailureAttempts: [1, 2],
            pruneFailureAttempts: [1]
        )
        let worker = makeWorker(historyStore: store)

        _ = await worker.bootstrap(at: firstDay)
        _ = await worker.sampleProcesses(applications: [], at: firstDay)
        let allFailures = await worker.sampleSystem(
            at: firstDay.addingTimeInterval(60)
        )
        let pruneRecovered = await worker.sampleSystem(at: secondDay)

        #expect(
            allFailures.presentation.viewState.freshnessText
                == "資料為最新 · 無法讀取歷史資料：測試讀取失敗"
                    + " · 無法寫入歷史資料：測試寫入失敗"
                    + " · 無法清理歷史資料：測試清理失敗"
        )
        #expect(
            pruneRecovered.presentation.viewState.freshnessText
                == "資料為最新 · 無法讀取歷史資料：測試讀取失敗"
                    + " · 無法寫入歷史資料：測試寫入失敗"
        )
        #expect(store.appendedRecords().isEmpty)
        #expect(store.recordedPruneCutoffs() == [
            firstDay.addingTimeInterval(-48 * 60 * 60),
            secondDay.addingTimeInterval(-48 * 60 * 60),
        ])
    }

    private func makeWorker(
        pressure: MemoryPressureLevel = .normal,
        historyStore: FakeHistoryStore
    ) -> MonitorWorker {
        MonitorWorker(
            systemSampler: FakeSystemSampler(pressure: pressure),
            processSampler: FakeProcessSampler(),
            historyStore: historyStore
        )
    }

    private func appendedPointTimestamps(
        in store: FakeHistoryStore
    ) -> [Date] {
        store.appendedRecords().compactMap {
            guard case let .point(point) = $0 else {
                return nil
            }
            return point.timestamp
        }
    }

    private func appendedEventTimestamps(
        in store: FakeHistoryStore
    ) -> [Date] {
        store.appendedRecords().compactMap {
            guard case let .event(event) = $0 else {
                return nil
            }
            return event.timestamp
        }
    }
}

private struct FakeSystemSampler: SystemMemorySampling {
    let pressure: MemoryPressureLevel

    func sample(at timestamp: Date) -> SystemMemorySnapshot? {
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
            swap: SwapUsage(totalBytes: 1_000, usedBytes: 100),
            pressure: pressure
        )
    }
}

private struct FakeProcessSampler: ProcessSampling {
    func sampleCurrentUserProcesses() throws -> [ProcessSample] {
        []
    }
}

private final class FakeHistoryStore: HistoryStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let records: [HistoryRecord]
    private let loadFailureAttempts: Set<Int>
    private let appendFailureAttempts: Set<Int>
    private let pruneFailureAttempts: Set<Int>
    private var loadAttemptCount = 0
    private var appendAttemptCount = 0
    private var loadCutoffs: [Date] = []
    private var pruneCutoffs: [Date] = []
    private var appends: [HistoryRecord] = []

    init(
        records: [HistoryRecord] = [],
        loadFailureAttempts: Set<Int> = [],
        appendFailureAttempts: Set<Int> = [],
        pruneFailureAttempts: Set<Int> = []
    ) {
        self.records = records
        self.loadFailureAttempts = loadFailureAttempts
        self.appendFailureAttempts = appendFailureAttempts
        self.pruneFailureAttempts = pruneFailureAttempts
    }

    func append(_ record: HistoryRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        appendAttemptCount += 1
        if appendFailureAttempts.contains(appendAttemptCount) {
            throw FakeHistoryError.appendFailed
        }
        appends.append(record)
    }

    func load(since cutoff: Date) throws -> [HistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        loadAttemptCount += 1
        loadCutoffs.append(cutoff)
        if loadFailureAttempts.contains(loadAttemptCount) {
            throw FakeHistoryError.loadFailed
        }
        return records
            .filter { $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
    }

    func prune(before cutoff: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        pruneCutoffs.append(cutoff)
        if pruneFailureAttempts.contains(pruneCutoffs.count) {
            throw FakeHistoryError.pruneFailed
        }
    }

    func appendedRecords() -> [HistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        return appends
    }

    func recordedLoadCutoffs() -> [Date] {
        lock.lock()
        defer { lock.unlock() }
        return loadCutoffs
    }

    func recordedPruneCutoffs() -> [Date] {
        lock.lock()
        defer { lock.unlock() }
        return pruneCutoffs
    }
}

private enum FakeHistoryError: LocalizedError {
    case loadFailed
    case appendFailed
    case pruneFailed

    var errorDescription: String? {
        switch self {
        case .loadFailed:
            return "測試讀取失敗"
        case .appendFailed:
            return "測試寫入失敗"
        case .pruneFailed:
            return "測試清理失敗"
        }
    }
}

private func point(at timestamp: Date) -> HistoryPoint {
    HistoryPoint(
        timestamp: timestamp,
        pressure: .normal,
        freeBytes: 100,
        compressedBytes: 200,
        swapUsedBytes: 300
    )
}

private func event(
    at timestamp: Date,
    level: MemoryPressureLevel
) -> PressureEvent {
    PressureEvent(
        timestamp: timestamp,
        level: level,
        topGroups: [],
        footprintGrowthBytes: nil,
        activeBytes: 200,
        wiredBytes: 300,
        compressedBytes: 400,
        swapUsedBytes: 500
    )
}
