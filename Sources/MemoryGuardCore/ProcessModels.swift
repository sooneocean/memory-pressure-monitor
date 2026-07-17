import Foundation

public struct ProcessSample: Equatable, Sendable {
    public let pid: Int32
    public let parentPID: Int32
    public let userID: UInt32
    public let name: String
    public let executablePath: String
    public let footprintBytes: UInt64?
    public let startTime: Date?

    public init(
        pid: Int32,
        parentPID: Int32,
        userID: UInt32,
        name: String,
        executablePath: String,
        footprintBytes: UInt64?,
        startTime: Date?
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.userID = userID
        self.name = name
        self.executablePath = executablePath
        self.footprintBytes = footprintBytes
        self.startTime = startTime
    }
}

public struct ApplicationIdentity: Equatable, Hashable, Sendable {
    public let pid: Int32
    public let name: String
    public let bundleIdentifier: String?

    public init(pid: Int32, name: String, bundleIdentifier: String?) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
    }
}

public enum ProcessGroupIdentity: Equatable, Hashable, Sendable {
    case application(ApplicationIdentity)
    case command(rootPID: Int32, name: String)
}

public struct ProcessGroup: Equatable, Sendable {
    public let identity: ProcessGroupIdentity
    public let processes: [ProcessSample]
    public let knownFootprintBytes: UInt64
    public let unavailableFootprintCount: Int

    public var footprintDescription: String {
        let known = ByteFormatting.memory(knownFootprintBytes)
        guard unavailableFootprintCount > 0 else {
            return known
        }
        return "\(known) + \(unavailableFootprintCount) unavailable"
    }

    public init(
        identity: ProcessGroupIdentity,
        processes: [ProcessSample],
        knownFootprintBytes: UInt64,
        unavailableFootprintCount: Int
    ) {
        self.identity = identity
        self.processes = processes
        self.knownFootprintBytes = knownFootprintBytes
        self.unavailableFootprintCount = unavailableFootprintCount
    }
}

public enum TerminationTarget: Equatable, Sendable {
    case application(expectedApplication: ApplicationIdentity, expectedRoot: ProcessSample)
    case subtree(expectedRoot: ProcessSample)
}

public enum TerminationRejectionReason: Equatable, Sendable {
    case missingProcess
    case protectedPID
    case currentProcess
    case differentUser
    case protectedExecutable
    case startTimeMismatch
    case identityMismatch
}

public struct TerminationRejection: Equatable, Sendable {
    public let process: ProcessSample
    public let reason: TerminationRejectionReason

    public init(process: ProcessSample, reason: TerminationRejectionReason) {
        self.process = process
        self.reason = reason
    }
}

public struct TerminationPlan: Equatable, Sendable {
    public let eligibleLeafFirst: [ProcessSample]
    public let rejected: [TerminationRejection]

    public init(
        eligibleLeafFirst: [ProcessSample],
        rejected: [TerminationRejection]
    ) {
        self.eligibleLeafFirst = eligibleLeafFirst
        self.rejected = rejected
    }
}
