import Foundation

public struct PressureEventGroup: Codable, Equatable, Sendable {
    public let name: String
    public let footprintBytes: UInt64

    public init(name: String, footprintBytes: UInt64) {
        self.name = name
        self.footprintBytes = footprintBytes
    }
}

public struct PressureEvent: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let level: MemoryPressureLevel
    public let topGroups: [PressureEventGroup]
    public let footprintGrowthBytes: Int64?
    public let activeBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let swapUsedBytes: UInt64

    public init(
        timestamp: Date,
        level: MemoryPressureLevel,
        topGroups: [PressureEventGroup],
        footprintGrowthBytes: Int64?,
        activeBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        swapUsedBytes: UInt64
    ) {
        self.timestamp = timestamp
        self.level = level
        self.topGroups = topGroups
        self.footprintGrowthBytes = footprintGrowthBytes
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.swapUsedBytes = swapUsedBytes
    }
}

public struct PressureDecision: Equatable, Sendable {
    public let event: PressureEvent?

    public init(event: PressureEvent?) {
        self.event = event
    }
}

public struct HistoryPoint: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let pressure: MemoryPressureLevel
    public let freeBytes: UInt64
    public let compressedBytes: UInt64
    public let swapUsedBytes: UInt64

    public init(
        timestamp: Date,
        pressure: MemoryPressureLevel,
        freeBytes: UInt64,
        compressedBytes: UInt64,
        swapUsedBytes: UInt64
    ) {
        self.timestamp = timestamp
        self.pressure = pressure
        self.freeBytes = freeBytes
        self.compressedBytes = compressedBytes
        self.swapUsedBytes = swapUsedBytes
    }

    public init(snapshot: SystemMemorySnapshot) {
        self.init(
            timestamp: snapshot.timestamp,
            pressure: snapshot.pressure,
            freeBytes: snapshot.freeBytes,
            compressedBytes: snapshot.compressedBytes,
            swapUsedBytes: snapshot.swap.usedBytes
        )
    }
}

public enum HistoryRecord: Codable, Equatable, Sendable {
    case point(HistoryPoint)
    case event(PressureEvent)

    public var timestamp: Date {
        switch self {
        case let .point(point):
            return point.timestamp
        case let .event(event):
            return event.timestamp
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case point
        case event
    }

    private enum Kind: String, Codable {
        case point
        case event
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .point:
            self = .point(try container.decode(HistoryPoint.self, forKey: .point))
        case .event:
            self = .event(try container.decode(PressureEvent.self, forKey: .event))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .point(point):
            try container.encode(Kind.point, forKey: .kind)
            try container.encode(point, forKey: .point)
        case let .event(event):
            try container.encode(Kind.event, forKey: .kind)
            try container.encode(event, forKey: .event)
        }
    }
}
