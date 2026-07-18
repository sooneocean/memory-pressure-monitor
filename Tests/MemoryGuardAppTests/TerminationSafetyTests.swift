import AppKit
import Foundation
import MemoryGuardCore
import Testing
@testable import MemoryGuard

@MainActor
struct TerminationSafetyTests {
    @Test func selectingDevelopmentChildTargetsThatExactSubtree() throws {
        let root = sample(pid: 10, parentPID: 1)
        let child = sample(pid: 11, parentPID: 10)
        let group = ProcessGroup(
            identity: .command(rootPID: root.pid, name: "worker"),
            processes: [root, child],
            knownFootprintBytes: 200,
            unavailableFootprintCount: 0
        )
        let controller = ProcessOutlineViewController()
        _ = controller.view
        controller.update(groups: [group])
        let outline = try #require(outlineView(in: controller.view))
        outline.expandItem(nil, expandChildren: true)

        #expect(outline.numberOfRows == 3)
        outline.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)

        #expect(controller.selectedTerminationTarget == .subtree(expectedRoot: child))
    }

    @Test func confirmationRejectsChangedAddedOrMissingAffectedIdentity() {
        let root = sample(pid: 20, parentPID: 1)
        let helper = sample(pid: 21, parentPID: 20)
        let changedHelper = sample(
            pid: helper.pid,
            parentPID: root.pid,
            startTime: Date(timeIntervalSince1970: 200)
        )
        let addedHelper = sample(pid: 22, parentPID: root.pid)
        let initial = validation(eligible: [root], affected: [root, helper])

        #expect(initial.hasSameConfirmedIdentities(as: validation(
            eligible: [root],
            affected: [root, changedHelper]
        )) == false)
        #expect(initial.hasSameConfirmedIdentities(as: validation(
            eligible: [root],
            affected: [root, helper, addedHelper]
        )) == false)
        #expect(initial.hasSameConfirmedIdentities(as: validation(
            eligible: [root],
            affected: [root]
        )) == false)
    }

    @Test func applicationChildrenKeepTheValidatedApplicationTarget() throws {
        let root = sample(pid: 30, parentPID: 1)
        let child = sample(pid: 31, parentPID: root.pid)
        let application = ApplicationIdentity(
            pid: root.pid,
            name: "Example",
            bundleIdentifier: "com.example.app"
        )

        let outline = ProcessOutlineBuilder.build(group: ProcessGroup(
            identity: .application(application),
            processes: [root, child],
            knownFootprintBytes: 200,
            unavailableFootprintCount: 0
        ))

        #expect(node(for: child.pid, in: outline)?.target == .application(
            expectedApplication: application,
            expectedRoot: root
        ))
    }

    @Test func outlineBuilderKeepsEachPIDOnceWhenParentsCycle() {
        let first = sample(pid: 40, parentPID: 41)
        let second = sample(pid: 41, parentPID: 40)
        let outline = ProcessOutlineBuilder.build(group: ProcessGroup(
            identity: .command(rootPID: first.pid, name: "cycle"),
            processes: [first, second],
            knownFootprintBytes: 200,
            unavailableFootprintCount: 0
        ))

        let pids = processNodes(in: outline).compactMap { $0.process?.pid }
        #expect(pids.sorted() == [first.pid, second.pid])
        #expect(Set(pids).count == pids.count)
    }

    @Test func dispatcherSendsEverySubtreeMemberLeafFirst() {
        let root = sample(pid: 50, parentPID: 1)
        let child = sample(pid: 51, parentPID: root.pid)
        let grandchild = sample(pid: 52, parentPID: child.pid)
        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: root,
            currentProcesses: [root, child, grandchild],
            currentPID: 99,
            currentUID: 501
        )
        let signalSender = FakeSignalSender()
        let dispatcher = TerminationDispatcher(
            signalSender: signalSender,
            applicationTerminator: FakeApplicationTerminator()
        )

        let outcome = dispatcher.dispatch(
            target: .subtree(expectedRoot: root),
            plan: plan
        )

        #expect(signalSender.sentPIDs == [grandchild.pid, child.pid, root.pid])
        #expect(outcome.failedProcesses.isEmpty)
    }

    @Test func allSignalFailuresKeepExactFailedPIDsAndNeverFormatSuccess() {
        let root = sample(pid: 60, parentPID: 1)
        let child = sample(pid: 61, parentPID: root.pid)
        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: root,
            currentProcesses: [root, child],
            currentPID: 99,
            currentUID: 501
        )
        let dispatcher = TerminationDispatcher(
            signalSender: FakeSignalSender(rejectedPIDs: [root.pid, child.pid]),
            applicationTerminator: FakeApplicationTerminator()
        )
        let outcome = dispatcher.dispatch(
            target: .subtree(expectedRoot: root),
            plan: plan
        )

        let presentation = TerminationResultFormatter.format(
            outcome: outcome,
            survivors: [root, child]
        )

        #expect(outcome.failedProcesses.map(\.pid) == [child.pid, root.pid])
        #expect(presentation.title != "程序已結束")
        #expect(presentation.detail.contains("PID \(root.pid)"))
        #expect(presentation.detail.contains("PID \(child.pid)"))
        #expect(presentation.detail.contains("未能送出正常結束要求"))
        #expect(presentation.detail.contains("仍在執行"))
    }

    @Test func helperSurvivorPreventsApplicationSuccessAfterRootExits() {
        let root = sample(pid: 70, parentPID: 1)
        let helper = sample(pid: 71, parentPID: root.pid)
        let presentation = TerminationResultFormatter.format(
            outcome: TerminationDispatchOutcome(attemptedProcesses: [root], failedProcesses: []),
            survivors: [helper]
        )

        #expect(presentation.title == "仍有程序存活")
        #expect(presentation.detail.contains("PID \(helper.pid)"))
        #expect(presentation.detail.contains("PID \(root.pid)") == false)
    }

    @Test func partialSignalFailuresAndSurvivorsShowBothExactSections() {
        let failed = sample(pid: 75, parentPID: 1)
        let survivor = sample(pid: 76, parentPID: failed.pid)

        let presentation = TerminationResultFormatter.format(
            outcome: TerminationDispatchOutcome(
                attemptedProcesses: [survivor, failed],
                failedProcesses: [failed]
            ),
            survivors: [survivor]
        )

        #expect(presentation.title == "仍有程序存活")
        #expect(presentation.detail.contains("未能送出正常結束要求"))
        #expect(presentation.detail.contains("PID \(failed.pid)"))
        #expect(presentation.detail.contains("仍在執行"))
        #expect(presentation.detail.contains("PID \(survivor.pid)"))
    }

    @Test func applicationTracksAllAffectedIdentitiesAndSubtreeTracksIntendedSignals() {
        let root = sample(pid: 77, parentPID: 1)
        let helper = sample(pid: 78, parentPID: root.pid)
        let application = ApplicationIdentity(
            pid: root.pid,
            name: "Example",
            bundleIdentifier: "com.example.app"
        )
        let applicationValidation = TerminationValidation(
            target: .application(expectedApplication: application, expectedRoot: root),
            plan: TerminationPlan(eligibleLeafFirst: [root], rejected: []),
            currentFootprintBytes: 0,
            currentProcessCount: 2,
            affectedNames: [root.name, helper.name],
            affectedIdentities: [processIdentity(root), processIdentity(helper)]
        )
        let subtreeValidation = validation(eligible: [helper, root], affected: [root, helper])

        #expect(Set(applicationValidation.identitiesToVerifyAfterDispatch()) == Set([
            processIdentity(root), processIdentity(helper),
        ]))
        #expect(subtreeValidation.identitiesToVerifyAfterDispatch() == [
            processIdentity(helper), processIdentity(root),
        ])
    }

    @Test func workerValidationRetainsEveryConfirmedApplicationIdentity() async throws {
        let root = sample(pid: 79, parentPID: 1)
        let helper = sample(pid: 80, parentPID: root.pid)
        let application = ApplicationIdentity(
            pid: root.pid,
            name: "Example",
            bundleIdentifier: "com.example.app"
        )
        let worker = MonitorWorker(
            processSampler: StaticProcessSampler(processes: [root, helper])
        )

        let validation = try #require(await worker.validateTermination(
            target: .application(expectedApplication: application, expectedRoot: root),
            currentPID: 99,
            currentUID: 501
        ))

        #expect(Set(validation.affectedIdentities) == Set([
            processIdentity(root), processIdentity(helper),
        ]))
    }

    @Test func rejectedApplicationTerminationNamesTheApplicationPID() {
        let root = sample(pid: 80, parentPID: 1)
        let application = ApplicationIdentity(
            pid: root.pid,
            name: "Example",
            bundleIdentifier: "com.example.app"
        )
        let dispatcher = TerminationDispatcher(
            signalSender: FakeSignalSender(),
            applicationTerminator: FakeApplicationTerminator(shouldTerminate: false)
        )

        let outcome = dispatcher.dispatch(
            target: .application(expectedApplication: application, expectedRoot: root),
            plan: TerminationPlan(eligibleLeafFirst: [root], rejected: [])
        )
        let presentation = TerminationResultFormatter.format(
            outcome: outcome,
            survivors: []
        )

        #expect(outcome.failedProcesses.map(\.pid) == [root.pid])
        #expect(presentation.title != "程序已結束")
        #expect(presentation.detail.contains("PID \(root.pid)"))
    }

    private func outlineView(in view: NSView) -> NSOutlineView? {
        if let outline = view as? NSOutlineView {
            return outline
        }
        for child in view.subviews {
            if let outline = outlineView(in: child) {
                return outline
            }
        }
        return nil
    }

    private func sample(
        pid: Int32,
        parentPID: Int32,
        userID: UInt32 = 501,
        startTime: Date? = Date(timeIntervalSince1970: 100)
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            parentPID: parentPID,
            userID: userID,
            name: "process-\(pid)",
            executablePath: "/opt/bin/process-\(pid)",
            footprintBytes: 100,
            startTime: startTime
        )
    }

    private func validation(
        eligible: [ProcessSample],
        affected: [ProcessSample]
    ) -> TerminationValidation {
        TerminationValidation(
            target: .subtree(expectedRoot: eligible[0]),
            plan: TerminationPlan(eligibleLeafFirst: eligible, rejected: []),
            currentFootprintBytes: 0,
            currentProcessCount: affected.count,
            affectedNames: affected.map { $0.name },
            affectedIdentities: affected.map(processIdentity)
        )
    }

    private func processIdentity(_ process: ProcessSample) -> ProcessExecutionIdentity {
        ProcessExecutionIdentity(
            pid: process.pid,
            userID: process.userID,
            startTime: process.startTime!
        )
    }

    private func node(for pid: Int32, in root: ProcessOutlineNode) -> ProcessOutlineNode? {
        processNodes(in: root).first { $0.process?.pid == pid }
    }

    private func processNodes(in root: ProcessOutlineNode) -> [ProcessOutlineNode] {
        [root] + root.children.flatMap(processNodes(in:))
    }
}

private final class FakeSignalSender: SignalSending {
    private let rejectedPIDs: Set<Int32>
    private(set) var sentPIDs: [Int32] = []

    init(rejectedPIDs: Set<Int32> = []) {
        self.rejectedPIDs = rejectedPIDs
    }

    func sendSIGTERM(to process: ProcessSample) -> Bool {
        sentPIDs.append(process.pid)
        return !rejectedPIDs.contains(process.pid)
    }
}

private struct FakeApplicationTerminator: ApplicationTerminating {
    let shouldTerminate: Bool

    init(shouldTerminate: Bool = true) {
        self.shouldTerminate = shouldTerminate
    }

    func terminate(_ application: ApplicationIdentity) -> Bool {
        shouldTerminate
    }
}

private struct StaticProcessSampler: ProcessSampling {
    let processes: [ProcessSample]

    func sampleCurrentUserProcesses() throws -> [ProcessSample] {
        processes
    }
}
