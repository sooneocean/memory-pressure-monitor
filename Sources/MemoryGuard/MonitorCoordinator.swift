import AppKit
import Foundation
import MemoryGuardCore

struct MonitorPresentation: Sendable {
    let viewState: AppViewState
    let snapshot: SystemMemorySnapshot?
    let groups: [ProcessGroup]?
}

struct ProcessExecutionIdentity: Hashable, Sendable {
    let pid: Int32
    let userID: UInt32
    let startTime: Date
}

struct TerminationValidation: Sendable {
    let target: TerminationTarget
    let plan: TerminationPlan
    let currentFootprintBytes: UInt64
    let currentProcessCount: Int
    let affectedNames: [String]
    let affectedIdentities: [ProcessExecutionIdentity]

    var eligibleIdentities: [ProcessExecutionIdentity] {
        plan.eligibleLeafFirst.compactMap { process in
            guard let startTime = process.startTime else {
                return nil
            }
            return ProcessExecutionIdentity(
                pid: process.pid,
                userID: process.userID,
                startTime: startTime
            )
        }
    }

    var hasCompleteAffectedIdentities: Bool {
        affectedIdentities.count == currentProcessCount
            && Set(affectedIdentities).count == affectedIdentities.count
    }

    func hasSameConfirmedIdentities(as other: TerminationValidation) -> Bool {
        hasSameIdentitySet(eligibleIdentities, other.eligibleIdentities)
            && hasSameIdentitySet(affectedIdentities, other.affectedIdentities)
    }

    func identitiesToVerifyAfterDispatch() -> [ProcessExecutionIdentity] {
        switch target {
        case .application:
            return affectedIdentities
        case .subtree:
            return eligibleIdentities
        }
    }

    private func hasSameIdentitySet(
        _ first: [ProcessExecutionIdentity],
        _ second: [ProcessExecutionIdentity]
    ) -> Bool {
        let firstSet = Set(first)
        let secondSet = Set(second)
        return first.count == firstSet.count
            && second.count == secondSet.count
            && firstSet == secondSet
    }
}

struct WorkerResult: Sendable {
    let presentation: MonitorPresentation
    let newEvent: PressureEvent?
}

protocol MonitorWorking: Sendable {
    func bootstrap(at now: Date) async -> WorkerResult
    func sampleSystem(at timestamp: Date) async -> WorkerResult
    func sampleProcesses(
        applications: [ApplicationIdentity],
        at timestamp: Date
    ) async -> WorkerResult
    func validateTermination(
        target: TerminationTarget,
        currentPID: Int32,
        currentUID: UInt32
    ) async -> TerminationValidation?
    func survivingProcesses(
        matching identities: [ProcessExecutionIdentity]
    ) async -> [ProcessSample]?
}

protocol PresentationYielding: Sendable {
    func yield() async
}

struct TaskPresentationYielder: PresentationYielding {
    func yield() async {
        await Task.yield()
    }
}

actor MonitorWorker: MonitorWorking {
    private enum HistoryOperation: Hashable {
        case load
        case append
        case prune

        static let displayOrder: [HistoryOperation] = [
            .load,
            .append,
            .prune,
        ]
    }

    private let systemSampler: any SystemMemorySampling
    private let processSampler: any ProcessSampling
    private let historyStore: any HistoryStoring
    private var analyzer = PressureAnalyzer()
    private var growthTracker = GroupGrowthTracker()
    private var historyDeduplicator = WallClockMinuteDeduplicator()
    private var historyPruneGate = WallClockDailyGate()
    private var systemSnapshot = LastValidValue<SystemMemorySnapshot>()
    private var processes = LastValidValue<[ProcessSample]>()
    private var groups = LastValidValue<[ProcessGroup]>()
    private var growthByGroup: [ProcessGroupIdentity: GroupGrowth] = [:]
    private var historyPoints: [HistoryPoint] = []
    private var pressureEvents: [PressureEvent] = []
    private var historyErrors: [HistoryOperation: String] = [:]

    init(
        systemSampler: any SystemMemorySampling = LiveSystemMemorySampler(),
        processSampler: any ProcessSampling = LiveProcessSampler(),
        historyStore: any HistoryStoring = JSONLHistoryStore()
    ) {
        self.systemSampler = systemSampler
        self.processSampler = processSampler
        self.historyStore = historyStore
    }

    func bootstrap(at now: Date = Date()) -> WorkerResult {
        let historyCutoff = now.addingTimeInterval(-24 * 60 * 60)
        do {
            let records = try historyStore.load(since: historyCutoff)
                .filter { $0.timestamp <= now }
            historyPoints = records.compactMap {
                if case let .point(point) = $0 {
                    return point
                }
                return nil
            }
            pressureEvents = records.compactMap {
                if case let .event(event) = $0 {
                    return event
                }
                return nil
            }
            historyDeduplicator = WallClockMinuteDeduplicator(
                seedTimestamp: historyPoints.map(\.timestamp).max(),
                now: now
            )
            analyzer.restoreCooldown(from: pressureEvents, at: now)
            clearHistoryError(for: .load)
        } catch {
            historyErrors[.load] = "無法讀取歷史資料：\(error.localizedDescription)"
        }
        pruneHistoryIfNeeded(at: now)
        return result()
    }

    func sampleSystem(at timestamp: Date = Date()) -> WorkerResult {
        guard let snapshot = systemSampler.sample(at: timestamp) else {
            systemSnapshot.markFailure()
            return result()
        }

        systemSnapshot.accept(snapshot)
        // A process scan is part of a coherent observation.  In particular, do
        // not turn a fresh system-only value into a history point or a warning
        // whose top-process context is known to be stale.
        guard !groups.isStale else {
            return result()
        }
        let currentGroups = groups.value ?? []
        let decision = analyzer.ingest(snapshot: snapshot, groups: currentGroups)

        if historyDeduplicator.shouldRecord(at: snapshot.timestamp) {
            let point = HistoryPoint(snapshot: snapshot)
            historyPoints.append(point)
            appendHistory(.point(point))
        }

        if let event = decision.event {
            pressureEvents.append(event)
            appendHistory(.event(event))
        }
        trimHistory(relativeTo: snapshot.timestamp)
        pruneHistoryIfNeeded(at: snapshot.timestamp)
        return result(newEvent: decision.event)
    }

    func sampleProcesses(
        applications: [ApplicationIdentity],
        at timestamp: Date = Date()
    ) -> WorkerResult {
        do {
            let samples = try processSampler.sampleCurrentUserProcesses()
            let currentGroups = ProcessTreeGrouper.group(
                processes: samples,
                applications: applications
            )
            processes.accept(samples)
            groups.accept(currentGroups)
            growthByGroup = growthTracker.ingest(groups: currentGroups, at: timestamp)
        } catch {
            processes.markFailure()
            groups.markFailure()
        }
        return result()
    }

    func validateTermination(
        target: TerminationTarget,
        currentPID: Int32,
        currentUID: UInt32
    ) -> TerminationValidation? {
        guard let currentProcesses = try? processSampler.sampleCurrentUserProcesses() else {
            return nil
        }

        let initialPlan: TerminationPlan
        let affectedProcesses: [ProcessSample]
        let footprint: UInt64
        switch target {
        case let .application(expectedApplication, expectedRoot):
            initialPlan = SafeTerminationPlanner.planApplication(
                expectedApplication: expectedApplication,
                expectedRoot: expectedRoot,
                currentProcesses: currentProcesses,
                currentPID: currentPID,
                currentUID: currentUID
            )
            let matchingGroup = ProcessTreeGrouper.group(
                processes: currentProcesses,
                applications: [expectedApplication]
            ).first { $0.identity == .application(expectedApplication) }
            affectedProcesses = matchingGroup?.processes ?? initialPlan.eligibleLeafFirst
            footprint = matchingGroup?.knownFootprintBytes ?? sumFootprint(initialPlan.eligibleLeafFirst)
        case let .subtree(expectedRoot):
            initialPlan = SafeTerminationPlanner.planSubtree(
                expectedRoot: expectedRoot,
                currentProcesses: currentProcesses,
                currentPID: currentPID,
                currentUID: currentUID
            )
            affectedProcesses = initialPlan.eligibleLeafFirst + initialPlan.rejected.map(\.process)
            footprint = sumFootprint(affectedProcesses)
        }

        let plan = rejectMissingStartTimes(in: initialPlan)
        let affectedIdentities = affectedProcesses.compactMap(processIdentity)
        return TerminationValidation(
            target: target,
            plan: plan,
            currentFootprintBytes: footprint,
            currentProcessCount: affectedProcesses.count,
            affectedNames: affectedProcesses
                .filter { $0.startTime != nil }
                .map { "\($0.name)（PID \($0.pid)）" }
                .sorted(),
            affectedIdentities: affectedIdentities
        )
    }

    func survivingProcesses(
        matching identities: [ProcessExecutionIdentity]
    ) -> [ProcessSample]? {
        guard let currentProcesses = try? processSampler.sampleCurrentUserProcesses() else {
            return nil
        }
        let expected = Dictionary(
            identities.map { ($0.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return currentProcesses.filter { process in
            guard let identity = expected[process.pid], let startTime = process.startTime else {
                return false
            }
            return process.userID == identity.userID && startTime == identity.startTime
        }
        .sorted { $0.pid < $1.pid }
    }

    private func rejectMissingStartTimes(in plan: TerminationPlan) -> TerminationPlan {
        var eligible: [ProcessSample] = []
        var rejected = plan.rejected
        for process in plan.eligibleLeafFirst {
            guard process.startTime != nil else {
                rejected.append(
                    TerminationRejection(process: process, reason: .startTimeMismatch)
                )
                continue
            }
            eligible.append(process)
        }
        return TerminationPlan(eligibleLeafFirst: eligible, rejected: rejected)
    }

    private func processIdentity(_ process: ProcessSample) -> ProcessExecutionIdentity? {
        guard let startTime = process.startTime else {
            return nil
        }
        return ProcessExecutionIdentity(
            pid: process.pid,
            userID: process.userID,
            startTime: startTime
        )
    }

    private func sumFootprint(_ samples: [ProcessSample]) -> UInt64 {
        samples.reduce(0) { total, sample in
            guard let footprint = sample.footprintBytes else {
                return total
            }
            let (sum, overflow) = total.addingReportingOverflow(footprint)
            return overflow ? .max : sum
        }
    }

    private func appendHistory(_ record: HistoryRecord) {
        do {
            try historyStore.append(record)
            clearHistoryError(for: .append)
        } catch {
            historyErrors[.append] = "無法寫入歷史資料：\(error.localizedDescription)"
        }
    }

    private func pruneHistoryIfNeeded(at timestamp: Date) {
        guard historyPruneGate.shouldRun(at: timestamp) else {
            return
        }
        do {
            try historyStore.prune(
                before: timestamp.addingTimeInterval(-48 * 60 * 60)
            )
            clearHistoryError(for: .prune)
        } catch {
            historyErrors[.prune] = "無法清理歷史資料：\(error.localizedDescription)"
        }
    }

    private func clearHistoryError(for operation: HistoryOperation) {
        historyErrors[operation] = nil
    }

    private func trimHistory(relativeTo timestamp: Date) {
        let cutoff = timestamp.addingTimeInterval(-24 * 60 * 60)
        historyPoints.removeAll { $0.timestamp < cutoff }
        pressureEvents.removeAll { $0.timestamp < cutoff }
    }

    private func result(newEvent: PressureEvent? = nil) -> WorkerResult {
        let isStale = systemSnapshot.isStale || groups.isStale
        var viewState = AppViewState.make(
            snapshot: systemSnapshot.value,
            groups: groups.value,
            history: historyPoints,
            events: pressureEvents,
            isStale: isStale,
            growthByGroup: growthByGroup
        )
        let historyErrorMessages = HistoryOperation.displayOrder.compactMap {
            historyErrors[$0]
        }
        if !historyErrorMessages.isEmpty {
            viewState = AppViewState(
                pressureLabel: viewState.pressureLabel,
                pressureColor: viewState.pressureColor,
                freshnessText: (
                    [viewState.freshnessText] + historyErrorMessages
                ).joined(separator: " · "),
                activeText: viewState.activeText,
                wiredText: viewState.wiredText,
                compressedText: viewState.compressedText,
                swapText: viewState.swapText,
                topGroups: viewState.topGroups,
                allGroups: viewState.allGroups,
                processEmptyText: viewState.processEmptyText,
                history: viewState.history,
                events: viewState.events
            )
        }
        return WorkerResult(
            presentation: MonitorPresentation(
                viewState: viewState,
                snapshot: systemSnapshot.value,
                groups: groups.value
            ),
            newEvent: newEvent
        )
    }
}

@MainActor
final class MonitorCoordinator {
    var onStateChange: ((MonitorPresentation) -> Void)?
    var onPressureEvent: ((PressureEvent) -> Void)?

    private let worker: any MonitorWorking
    private let deliveryYielder: any PresentationYielding
    private var systemLoop: Task<Void, Never>?
    private var processLoop: Task<Void, Never>?
    private var deliveryTask: Task<Void, Never>?
    private var pendingPresentation: (
        token: Int,
        presentation: MonitorPresentation
    )?
    private var lifecycleGeneration = 0
    private var cadenceGeneration = 0
    private var deliveryGeneration = 0
    private var isRunning = false
    private var bootstrapCompleted = false
    private var dashboardVisible = false
    private var systemRequestInFlight = false
    private var processRequestInFlight = false

    private(set) var currentPresentation: MonitorPresentation?

    init(
        worker: any MonitorWorking = MonitorWorker(),
        deliveryYielder: any PresentationYielding = TaskPresentationYielder()
    ) {
        self.worker = worker
        self.deliveryYielder = deliveryYielder
    }

    deinit {
        systemLoop?.cancel()
        processLoop?.cancel()
        deliveryTask?.cancel()
    }

    func start() {
        lifecycleGeneration += 1
        cadenceGeneration += 1
        let currentLifecycle = lifecycleGeneration
        isRunning = true
        bootstrapCompleted = false
        cancelLoops()
        invalidatePendingDelivery()
        Task { [weak self] in
            guard let self else {
                return
            }
            let initial = await worker.bootstrap(at: Date())
            guard isRunning, lifecycleGeneration == currentLifecycle else {
                return
            }
            bootstrapCompleted = true
            enqueue(initial.presentation)
            startLoops(
                lifecycle: currentLifecycle,
                cadence: cadenceGeneration
            )
        }
    }

    func stop() {
        isRunning = false
        bootstrapCompleted = false
        lifecycleGeneration += 1
        cadenceGeneration += 1
        cancelLoops()
        invalidatePendingDelivery()
    }

    func setDashboardVisible(_ visible: Bool) {
        guard dashboardVisible != visible else {
            return
        }
        dashboardVisible = visible
        guard isRunning else {
            return
        }
        restartCadence()
    }

    func refreshImmediately() {
        guard isRunning else {
            return
        }
        let currentLifecycle = lifecycleGeneration
        Task { [weak self] in
            guard let self else {
                return
            }
            await sampleSystem(lifecycle: currentLifecycle)
            await sampleProcesses(lifecycle: currentLifecycle)
        }
    }

    func validateTermination(_ target: TerminationTarget) async -> TerminationValidation? {
        await worker.validateTermination(
            target: target,
            currentPID: ProcessInfo.processInfo.processIdentifier,
            currentUID: getuid()
        )
    }

    func survivingProcesses(
        matching identities: [ProcessExecutionIdentity]
    ) async -> [ProcessSample]? {
        await worker.survivingProcesses(matching: identities)
    }

    private func restartCadence() {
        cadenceGeneration += 1
        cancelLoops()
        invalidatePendingDelivery()
        guard bootstrapCompleted else {
            return
        }
        startLoops(
            lifecycle: lifecycleGeneration,
            cadence: cadenceGeneration
        )
    }

    private func cancelLoops() {
        systemLoop?.cancel()
        processLoop?.cancel()
        systemLoop = nil
        processLoop = nil
    }

    private func startLoops(lifecycle: Int, cadence cadenceGeneration: Int) {
        let cadence = MonitoringPolicy.cadence(isDashboardVisible: dashboardVisible)

        systemLoop = Task { [weak self] in
            guard let self else {
                return
            }
            while !Task.isCancelled,
                  isRunning,
                  lifecycle == lifecycleGeneration,
                  cadenceGeneration == self.cadenceGeneration
            {
                await sampleSystem(lifecycle: lifecycle)
                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(cadence.systemInterval * 1_000_000_000)
                    )
                } catch {
                    return
                }
            }
        }

        processLoop = Task { [weak self] in
            guard let self else {
                return
            }
            while !Task.isCancelled,
                  isRunning,
                  lifecycle == lifecycleGeneration,
                  cadenceGeneration == self.cadenceGeneration
            {
                await sampleProcesses(lifecycle: lifecycle)
                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(cadence.processInterval * 1_000_000_000)
                    )
                } catch {
                    return
                }
            }
        }
    }

    private func sampleSystem(lifecycle requestedLifecycle: Int) async {
        guard isRunning,
              requestedLifecycle == lifecycleGeneration,
              !systemRequestInFlight
        else {
            return
        }
        systemRequestInFlight = true
        defer { systemRequestInFlight = false }
        let update = await worker.sampleSystem(at: Date())
        guard isRunning, requestedLifecycle == lifecycleGeneration else {
            return
        }
        enqueue(update.presentation)
        if let event = update.newEvent {
            onPressureEvent?(event)
        }
    }

    private func sampleProcesses(lifecycle requestedLifecycle: Int) async {
        guard isRunning,
              requestedLifecycle == lifecycleGeneration,
              !processRequestInFlight
        else {
            return
        }
        processRequestInFlight = true
        defer { processRequestInFlight = false }
        let applications = runningApplicationIdentities()
        let update = await worker.sampleProcesses(
            applications: applications,
            at: Date()
        )
        guard isRunning, requestedLifecycle == lifecycleGeneration else {
            return
        }
        enqueue(update.presentation)
    }

    private func runningApplicationIdentities() -> [ApplicationIdentity] {
        NSWorkspace.shared.runningApplications.compactMap { application in
            let pid = application.processIdentifier
            guard pid > 0, !application.isTerminated else {
                return nil
            }
            return ApplicationIdentity(
                pid: pid,
                name: application.localizedName ?? "未命名應用程式",
                bundleIdentifier: application.bundleIdentifier
            )
        }
    }

    private func enqueue(_ presentation: MonitorPresentation) {
        let token = deliveryGeneration
        pendingPresentation = (token, presentation)
        guard deliveryTask == nil else {
            return
        }
        let deliveryYielder = self.deliveryYielder
        deliveryTask = Task { [weak self] in
            await deliveryYielder.yield()
            guard let self else {
                return
            }
            guard token == self.deliveryGeneration,
                  let pending = self.pendingPresentation,
                  pending.token == token
            else {
                return
            }
            self.pendingPresentation = nil
            self.deliveryTask = nil
            self.currentPresentation = pending.presentation
            self.onStateChange?(pending.presentation)
        }
    }

    private func invalidatePendingDelivery() {
        deliveryGeneration += 1
        deliveryTask?.cancel()
        deliveryTask = nil
        pendingPresentation = nil
    }
}
