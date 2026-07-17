import Foundation
import MemoryGuardCore
import Testing

struct SafeTerminationPlannerTests {
    @Test func targetRepresentsApplicationsAndExpectedSubtrees() {
        let application = ApplicationIdentity(pid: 40, name: "Example", bundleIdentifier: "com.example.app")
        let applicationRoot = sample(pid: 40, parentPID: 1)
        let root = sample(pid: 50, parentPID: 1)

        #expect(
            TerminationTarget.application(expectedApplication: application, expectedRoot: applicationRoot)
                == .application(expectedApplication: application, expectedRoot: applicationRoot)
        )
        #expect(TerminationTarget.subtree(expectedRoot: root) == .subtree(expectedRoot: root))
    }

    @Test func applicationValidationAllowsExactCurrentIdentity() {
        let application = ApplicationIdentity(pid: 40, name: "Example", bundleIdentifier: "com.example.app")
        let root = sample(pid: 40, parentPID: 1)

        let plan = SafeTerminationPlanner.planApplication(
            expectedApplication: application,
            expectedRoot: root,
            currentProcesses: [root],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst == [root])
        #expect(plan.rejected.isEmpty)
    }

    @Test func applicationValidationRejectsReusedPIDAndMissingStartTime() {
        let application = ApplicationIdentity(pid: 40, name: "Example", bundleIdentifier: "com.example.app")
        let expectedRoot = sample(pid: 40, parentPID: 1, startTime: Date(timeIntervalSince1970: 100))
        let reusedRoot = sample(pid: 40, parentPID: 1, startTime: Date(timeIntervalSince1970: 200))
        let startTimeMissing = sample(pid: 40, parentPID: 1, startTime: nil)

        let reusedPlan = SafeTerminationPlanner.planApplication(
            expectedApplication: application,
            expectedRoot: expectedRoot,
            currentProcesses: [reusedRoot],
            currentPID: 99,
            currentUID: 501
        )
        let missingStartTimePlan = SafeTerminationPlanner.planApplication(
            expectedApplication: application,
            expectedRoot: expectedRoot,
            currentProcesses: [startTimeMissing],
            currentPID: 99,
            currentUID: 501
        )

        #expect(reusedPlan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 40, in: reusedPlan) == .startTimeMismatch)
        #expect(missingStartTimePlan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 40, in: missingStartTimePlan) == .startTimeMismatch)
    }

    @Test func applicationValidationRejectsUIDMismatchAndDifferentOwner() {
        let application = ApplicationIdentity(pid: 40, name: "Example", bundleIdentifier: "com.example.app")
        let expectedRoot = sample(pid: 40, parentPID: 1, userID: 501)
        let replacedOwner = sample(pid: 40, parentPID: 1, userID: 502)
        let otherUserRoot = sample(pid: 40, parentPID: 1, userID: 502)

        let mismatchPlan = SafeTerminationPlanner.planApplication(
            expectedApplication: application,
            expectedRoot: expectedRoot,
            currentProcesses: [replacedOwner],
            currentPID: 99,
            currentUID: 501
        )
        let differentOwnerPlan = SafeTerminationPlanner.planApplication(
            expectedApplication: application,
            expectedRoot: otherUserRoot,
            currentProcesses: [otherUserRoot],
            currentPID: 99,
            currentUID: 501
        )

        #expect(mismatchPlan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 40, in: mismatchPlan) == .identityMismatch)
        #expect(differentOwnerPlan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 40, in: differentOwnerPlan) == .differentUser)
    }

    @Test func applicationValidationRejectsSelfProtectedPIDAndProtectedPaths() {
        let selfApplication = ApplicationIdentity(pid: 99, name: "Self", bundleIdentifier: nil)
        let selfRoot = sample(pid: 99, parentPID: 1)
        let zeroApplication = ApplicationIdentity(pid: 0, name: "Zero", bundleIdentifier: nil)
        let zeroRoot = sample(pid: 0, parentPID: 1)
        let oneApplication = ApplicationIdentity(pid: 1, name: "Launchd", bundleIdentifier: nil)
        let oneRoot = sample(pid: 1, parentPID: 0)
        let systemApplication = ApplicationIdentity(pid: 40, name: "System", bundleIdentifier: nil)
        let systemRoot = sample(pid: 40, parentPID: 1, path: "/System/Library/CoreServices/example")
        let libexecApplication = ApplicationIdentity(pid: 41, name: "Libexec", bundleIdentifier: nil)
        let libexecRoot = sample(pid: 41, parentPID: 1, path: "/usr/libexec/example")

        let selfPlan = SafeTerminationPlanner.planApplication(expectedApplication: selfApplication, expectedRoot: selfRoot, currentProcesses: [selfRoot], currentPID: 99, currentUID: 501)
        let zeroPlan = SafeTerminationPlanner.planApplication(expectedApplication: zeroApplication, expectedRoot: zeroRoot, currentProcesses: [zeroRoot], currentPID: 99, currentUID: 501)
        let onePlan = SafeTerminationPlanner.planApplication(expectedApplication: oneApplication, expectedRoot: oneRoot, currentProcesses: [oneRoot], currentPID: 99, currentUID: 501)
        let systemPlan = SafeTerminationPlanner.planApplication(expectedApplication: systemApplication, expectedRoot: systemRoot, currentProcesses: [systemRoot], currentPID: 99, currentUID: 501)
        let libexecPlan = SafeTerminationPlanner.planApplication(expectedApplication: libexecApplication, expectedRoot: libexecRoot, currentProcesses: [libexecRoot], currentPID: 99, currentUID: 501)

        #expect(rejectionReason(for: 99, in: selfPlan) == .currentProcess)
        #expect(rejectionReason(for: 0, in: zeroPlan) == .protectedPID)
        #expect(rejectionReason(for: 1, in: onePlan) == .protectedPID)
        #expect(rejectionReason(for: 40, in: systemPlan) == .protectedExecutable)
        #expect(rejectionReason(for: 41, in: libexecPlan) == .protectedExecutable)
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

    @Test func plannerRejectsCurrentRootUIDThatDiffersFromExpectedRoot() {
        let expectedRoot = sample(pid: 22, parentPID: 1, userID: 502)
        let currentRoot = sample(pid: 22, parentPID: 1, userID: 501)

        let plan = SafeTerminationPlanner.planSubtree(
            expectedRoot: expectedRoot,
            currentProcesses: [currentRoot],
            currentPID: 99,
            currentUID: 501
        )

        #expect(plan.eligibleLeafFirst.isEmpty)
        #expect(rejectionReason(for: 22, in: plan) == .identityMismatch)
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
