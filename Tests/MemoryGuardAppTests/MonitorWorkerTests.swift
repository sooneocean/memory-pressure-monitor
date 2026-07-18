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
    private let pruneFailureAttempts: Set<Int>
    private var loadCutoffs: [Date] = []
    private var pruneCutoffs: [Date] = []
    private var appends: [HistoryRecord] = []

    init(
        records: [HistoryRecord] = [],
        pruneFailureAttempts: Set<Int> = []
    ) {
        self.records = records
        self.pruneFailureAttempts = pruneFailureAttempts
    }

    func append(_ record: HistoryRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        appends.append(record)
    }

    func load(since cutoff: Date) throws -> [HistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        loadCutoffs.append(cutoff)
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
    case pruneFailed

    var errorDescription: String? {
        "測試清理失敗"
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
