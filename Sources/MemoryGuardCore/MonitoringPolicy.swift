import Foundation

public struct SamplingCadence: Equatable, Sendable {
    public let systemInterval: TimeInterval
    public let processInterval: TimeInterval

    public init(systemInterval: TimeInterval, processInterval: TimeInterval) {
        self.systemInterval = systemInterval
        self.processInterval = processInterval
    }
}

public enum MonitoringPolicy {
    public static func cadence(isDashboardVisible: Bool) -> SamplingCadence {
        if isDashboardVisible {
            return SamplingCadence(systemInterval: 1, processInterval: 3)
        }
        return SamplingCadence(systemInterval: 5, processInterval: 15)
    }
}

public struct WallClockMinuteDeduplicator: Sendable {
    private let calendar: Calendar
    private var lastRecordedMinute: Date?

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public init(
        seedTimestamp: Date?,
        now: Date,
        calendar: Calendar = .current
    ) {
        self.calendar = calendar
        guard let seedTimestamp, seedTimestamp <= now else {
            lastRecordedMinute = nil
            return
        }
        lastRecordedMinute = calendar.dateInterval(
            of: .minute,
            for: seedTimestamp
        )?.start
    }

    public mutating func shouldRecord(at timestamp: Date) -> Bool {
        guard let minute = calendar.dateInterval(of: .minute, for: timestamp)?.start else {
            return false
        }
        guard lastRecordedMinute.map({ minute > $0 }) ?? true else {
            return false
        }
        lastRecordedMinute = minute
        return true
    }
}

public struct WallClockDailyGate: Sendable {
    private let calendar: Calendar
    private var lastRunDay: Date?

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public mutating func shouldRun(at timestamp: Date) -> Bool {
        guard let day = calendar.dateInterval(of: .day, for: timestamp)?.start else {
            return false
        }
        guard lastRunDay.map({ day > $0 }) ?? true else {
            return false
        }
        lastRunDay = day
        return true
    }
}

public struct LastValidValue<Value: Sendable>: Sendable {
    public private(set) var value: Value?
    public private(set) var isStale: Bool

    public init() {
        value = nil
        isStale = true
    }

    public mutating func accept(_ newValue: Value) {
        value = newValue
        isStale = false
    }

    public mutating func markFailure() {
        isStale = true
    }
}
