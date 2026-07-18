import Foundation
import MemoryGuardCore
import Testing
@testable import MemoryGuard

@MainActor
struct MonitorCoordinatorTests {
    @Test func cadenceSwitchKeepsInFlightSystemEventAndPresentation() async {
        let criticalEvent = pressureEvent(at: Date(timeIntervalSince1970: 200))
        let critical = workerResult(
            presentationTimestamp: criticalEvent.timestamp,
            event: criticalEvent
        )
        let worker = ControlledCoordinatorWorker(
            systemResults: [.suspended(critical)]
        )
        let yielder = ControlledPresentationYielder()
        let coordinator = MonitorCoordinator(
            worker: worker,
            deliveryYielder: yielder
        )
        var deliveredEvents: [PressureEvent] = []
        var deliveredTimestamps: [Date] = []
        let criticalEventEnqueued = MainActorBarrier()
        coordinator.onPressureEvent = { event in
            deliveredEvents.append(event)
            if event == criticalEvent {
                criticalEventEnqueued.signal()
            }
        }
        coordinator.onStateChange = { presentation in
            if let timestamp = presentation.snapshot?.timestamp {
                deliveredTimestamps.append(timestamp)
            }
        }

        coordinator.start()
        await yielder.waitForPendingYield()
        await yielder.releaseAllPendingYields()
        await worker.waitForSystemRequest(count: 1)
        coordinator.setDashboardVisible(true)
        #expect(await worker.systemRequestCount() == 1)
        await worker.releaseSystemRequest(number: 1)
        await criticalEventEnqueued.wait()
        await yielder.waitForPendingYield()
        await yielder.releaseAllPendingYields()
        await settle()

        #expect(deliveredEvents == [criticalEvent])
        #expect(deliveredTimestamps.filter { $0 == criticalEvent.timestamp }.count == 1)
        coordinator.stop()
    }

    @Test func stopInvalidatesPresentationAlreadyWaitingForDelivery() async {
        let yielder = ControlledPresentationYielder()
        let worker = ControlledCoordinatorWorker()
        let coordinator = MonitorCoordinator(
            worker: worker,
            deliveryYielder: yielder
        )
        var deliveredTimestamps: [Date] = []
        coordinator.onStateChange = { presentation in
            if let timestamp = presentation.snapshot?.timestamp {
                deliveredTimestamps.append(timestamp)
            }
        }

        coordinator.start()
        await yielder.waitForYield(count: 1)
        coordinator.stop()
        await yielder.releaseYield(number: 1)
        await settle()

        #expect(deliveredTimestamps.isEmpty)
    }

    @Test func cancelledOldDeliveryCannotPublishOrClearNewCadenceDelivery() async {
        let oldTimestamp = Date(timeIntervalSince1970: 100)
        let newTimestamp = Date(timeIntervalSince1970: 200)
        let worker = ControlledCoordinatorWorker(
            bootstrapResult: workerResult(presentationTimestamp: oldTimestamp),
            systemResults: [
                .suspended(workerResult(presentationTimestamp: newTimestamp)),
            ]
        )
        let yielder = ControlledPresentationYielder()
        let coordinator = MonitorCoordinator(
            worker: worker,
            deliveryYielder: yielder
        )
        var deliveredTimestamps: [Date] = []
        coordinator.onStateChange = { presentation in
            if let timestamp = presentation.snapshot?.timestamp {
                deliveredTimestamps.append(timestamp)
            }
        }

        coordinator.start()
        await yielder.waitForYield(count: 1)
        await worker.waitForSystemRequest(count: 1)
        coordinator.setDashboardVisible(true)
        await worker.releaseSystemRequest(number: 1)
        await yielder.waitForYield(count: 2)
        await yielder.releaseYield(number: 2)
        await settle()
        await yielder.releaseYield(number: 1)
        await settle()

        #expect(deliveredTimestamps == [newTimestamp])
        #expect(coordinator.currentPresentation?.snapshot?.timestamp == newTimestamp)
        coordinator.stop()
    }

    @Test func dashboardVisibilityAfterStopDoesNotRestartSampling() async {
        let worker = ControlledCoordinatorWorker()
        let coordinator = MonitorCoordinator(
            worker: worker,
            deliveryYielder: ImmediatePresentationYielder()
        )

        coordinator.start()
        await worker.waitForSystemRequest(count: 1)
        coordinator.stop()
        let requestsAtStop = await worker.systemRequestCount()
        coordinator.setDashboardVisible(true)
        await settle()

        #expect(await worker.systemRequestCount() == requestsAtStop)
    }
}

private actor ControlledCoordinatorWorker: MonitorWorking {
    enum SystemResult {
        case immediate(WorkerResult)
        case suspended(WorkerResult)
    }

    private let bootstrapResult: WorkerResult
    private var systemResults: [SystemResult]
    private var latestResult: WorkerResult
    private var systemRequests = 0
    private var systemWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var suspendedSystemRequests: [
        (WorkerResult, CheckedContinuation<WorkerResult, Never>)
    ] = []
    private var isSystemCommitSuspended = false
    private var blockedProcessRequests: [
        CheckedContinuation<WorkerResult, Never>
    ] = []

    init(
        bootstrapResult: WorkerResult = workerResult(
            presentationTimestamp: Date(timeIntervalSince1970: 50)
        ),
        systemResults: [SystemResult] = []
    ) {
        self.bootstrapResult = bootstrapResult
        self.systemResults = systemResults
        self.latestResult = bootstrapResult
    }

    func bootstrap(at now: Date) async -> WorkerResult {
        bootstrapResult
    }

    func sampleSystem(at timestamp: Date) async -> WorkerResult {
        systemRequests += 1
        let readyWaiters = systemWaiters.filter { $0.0 <= systemRequests }
        systemWaiters.removeAll { $0.0 <= systemRequests }
        for (_, waiter) in readyWaiters {
            waiter.resume()
        }
        let result = systemResults.isEmpty
            ? .immediate(workerResult(presentationTimestamp: timestamp))
            : systemResults.removeFirst()
        switch result {
        case let .immediate(value):
            latestResult = value
            return value
        case let .suspended(value):
            isSystemCommitSuspended = true
            return await withCheckedContinuation { continuation in
                suspendedSystemRequests.append((value, continuation))
            }
        }
    }

    func sampleProcesses(
        applications: [ApplicationIdentity],
        at timestamp: Date
    ) async -> WorkerResult {
        guard isSystemCommitSuspended else {
            return latestResult
        }
        return await withCheckedContinuation { continuation in
            blockedProcessRequests.append(continuation)
        }
    }

    func validateTermination(
        target: TerminationTarget,
        currentPID: Int32,
        currentUID: UInt32
    ) async -> TerminationValidation? {
        nil
    }

    func survivingProcesses(
        matching identities: [ProcessExecutionIdentity]
    ) async -> [ProcessSample]? {
        []
    }

    func waitForSystemRequest(count: Int) async {
        guard systemRequests < count else {
            return
        }
        await withCheckedContinuation { continuation in
            systemWaiters.append((count, continuation))
        }
    }

    func releaseSystemRequest(number: Int) {
        let index = number - 1
        guard suspendedSystemRequests.indices.contains(index) else {
            return
        }
        let (result, continuation) = suspendedSystemRequests[index]
        latestResult = result
        isSystemCommitSuspended = false
        let processRequests = blockedProcessRequests
        blockedProcessRequests.removeAll()
        continuation.resume(returning: result)
        for processRequest in processRequests {
            processRequest.resume(returning: result)
        }
    }

    func systemRequestCount() -> Int {
        systemRequests
    }
}

private struct ImmediatePresentationYielder: PresentationYielding {
    func yield() async {
        await Task.yield()
    }
}

private actor ControlledPresentationYielder: PresentationYielding {
    private var continuations: [CheckedContinuation<Void, Never>?] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var pendingWaiters: [CheckedContinuation<Void, Never>] = []

    func yield() async {
        let callNumber = continuations.count + 1
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            let ready = waiters.filter { $0.0 <= callNumber }
            waiters.removeAll { $0.0 <= callNumber }
            for (_, waiter) in ready {
                waiter.resume()
            }
            for waiter in pendingWaiters {
                waiter.resume()
            }
            pendingWaiters.removeAll()
        }
    }

    func waitForYield(count: Int) async {
        guard continuations.count < count else {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append((count, continuation))
        }
    }

    func releaseYield(number: Int) {
        let index = number - 1
        guard continuations.indices.contains(index),
              let continuation = continuations[index]
        else {
            return
        }
        continuations[index] = nil
        continuation.resume()
    }

    func waitForPendingYield() async {
        guard continuations.contains(where: { $0 != nil }) else {
            await withCheckedContinuation { continuation in
                pendingWaiters.append(continuation)
            }
            return
        }
    }

    func releaseAllPendingYields() {
        let pending = continuations.compactMap { $0 }
        for index in continuations.indices {
            continuations[index] = nil
        }
        for continuation in pending {
            continuation.resume()
        }
    }
}

@MainActor
private final class MainActorBarrier {
    private var isSignalled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        isSignalled = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }

    func wait() async {
        guard !isSignalled else {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}

private func workerResult(
    presentationTimestamp: Date,
    event: PressureEvent? = nil
) -> WorkerResult {
    let snapshot = SystemMemorySnapshot(
        timestamp: presentationTimestamp,
        totalBytes: 1_000,
        pageSize: 4_096,
        freeBytes: 100,
        activeBytes: 200,
        inactiveBytes: 100,
        wiredBytes: 300,
        compressedBytes: 200,
        purgeableBytes: 0,
        fileBackedBytes: 0,
        swap: SwapUsage(totalBytes: 1_000, usedBytes: 100),
        pressure: event?.level ?? .normal
    )
    let viewState = AppViewState.make(
        snapshot: snapshot,
        groups: [],
        history: [],
        events: event.map { [$0] } ?? [],
        isStale: false,
        growthByGroup: [:]
    )
    return WorkerResult(
        presentation: MonitorPresentation(
            viewState: viewState,
            snapshot: snapshot,
            groups: []
        ),
        newEvent: event
    )
}

private func pressureEvent(at timestamp: Date) -> PressureEvent {
    PressureEvent(
        timestamp: timestamp,
        level: .critical,
        topGroups: [],
        footprintGrowthBytes: nil,
        activeBytes: 200,
        wiredBytes: 300,
        compressedBytes: 200,
        swapUsedBytes: 100
    )
}

private func settle() async {
    for _ in 0..<20 {
        await Task.yield()
    }
}
