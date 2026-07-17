import Foundation
import MemoryGuardCore
import Testing

struct SafeTerminationPlannerTests {
    @Test func targetRepresentsApplicationsAndExpectedSubtrees() {
        let application = ApplicationIdentity(pid: 40, name: "Example", bundleIdentifier: "com.example.app")
        let root = sample(pid: 50, parentPID: 1)

        #expect(TerminationTarget.application(application) == .application(application))
        #expect(TerminationTarget.subtree(expectedRoot: root) == .subtree(expectedRoot: root))
    }

    @Test func plannerRejectsProtectedProcessesAndDifferentOwners() {
        let root = sample(pid: 10, parentPID: 1)
        let zero = sample(pid: 0, parentPID: 10)
        let launchd = sample(pid: 1, parentPID: 10)
        let current = sample(pid: 99, parentPID: 10)
        let otherUser = sample(pid: 12, parentPID: 10, userID: 502)
        let system = sample(pid: 13, parentPID: 10, path: "/System/Library/CoreServices/example")
        let libexec = sample(pid: 14, parentPID: 10, path: "/usr/libexec/example")

        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: root,
            currentProcesses: [root, zero, launchd, current, otherUser, system, libexec],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst.map(\.pid) == [10])
        #expect(rejectionReason(for: 0, in: plan) == .protectedPID)
        #expect(rejectionReason(for: 1, in: plan) == .protectedPID)
        #expect(rejectionReason(for: 99, in: plan) == .currentProcess)
        #expect(rejectionReason(for: 12, in: plan) == .differentUser)
        #expect(rejectionReason(for: 13, in: plan) == .protectedExecutable)
        #expect(rejectionReason(for: 14, in: plan) == .protectedExecutable)
    }

    @Test func plannerRejectsReusedRootPIDWhenStartTimeChanged() {
        let expectedRoot = sample(pid: 20, parentPID: 1, startTime: Date(timeIntervalSince1970: 100))
        let reusedRoot = sample(pid: 20, parentPID: 1, startTime: Date(timeIntervalSince1970: 200))
        let child = sample(pid: 21, parentPID: 20)

        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: expectedRoot,
            currentProcesses: [reusedRoot, child],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 20, in: plan) == .startTimeMismatch)
    }

    @Test func plannerRejectsMissingExpectedRootExplicitly() {
        let expectedRoot = sample(pid: 25, parentPID: 1)

        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: expectedRoot,
            currentProcesses: [],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst.isEmpty)
        #expect(plan.rejected == [
            TerminationRejection(process: expectedRoot, reason: .missingProcess),
        ])
    }

    @Test func eligibleDescendantsAreDeepestFirstWithRootLast() {
        let root = sample(pid: 30, parentPID: 1)
        let firstChild = sample(pid: 31, parentPID: 30)
        let secondChild = sample(pid: 32, parentPID: 30)
        let grandchild = sample(pid: 33, parentPID: 31)
        let unrelated = sample(pid: 34, parentPID: 1)

        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: root,
            currentProcesses: [root, firstChild, secondChild, grandchild, unrelated],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst.map(\.pid) == [33, 31, 32, 30])
        #expect(plan.rejected.isEmpty)
    }

    private func rejectionReason(
        for pid: Int32,
        in plan: TerminationPlan
    ) -> TerminationRejectionReason? {
        plan.rejected.first { $0.process.pid == pid }?.reason
    }

    private func sample(
        pid: Int32,
        parentPID: Int32,
        userID: UInt32 = 501,
        path: String = "/Applications/Example.app/Contents/MacOS/Example",
        startTime: Date? = Date(timeIntervalSince1970: 100)
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            parentPID: parentPID,
            userID: userID,
            name: "process-\(pid)",
            executablePath: path,
            footprintBytes: 100,
            startTime: startTime
        )
    }
}
