@_exported import Foundation

public enum MemoryPressureLevel: String, Codable, CaseIterable, Equatable, Sendable {
    case normal
    case warning
    case critical
    case unknown

    public init(rawKernelValue: Int32) {
        switch rawKernelValue {
        case 1:
            self = .normal
        case 2:
            self = .warning
        case 4:
            self = .critical
        default:
            self = .unknown
        }
    }
}

public struct RawVMStatistics: Codable, Equatable, Sendable {
    public let freePages: UInt64
    public let activePages: UInt64
    public let inactivePages: UInt64
    public let wiredPages: UInt64
    public let compressedPages: UInt64
    public let purgeablePages: UInt64
    public let fileBackedPages: UInt64

    public init(
        freePages: UInt64,
        activePages: UInt64,
        inactivePages: UInt64,
        wiredPages: UInt64,
        compressedPages: UInt64,
        purgeablePages: UInt64,
        fileBackedPages: UInt64
    ) {
        self.freePages = freePages
        self.activePages = activePages
        self.inactivePages = inactivePages
        self.wiredPages = wiredPages
        self.compressedPages = compressedPages
        self.purgeablePages = purgeablePages
        self.fileBackedPages = fileBackedPages
    }
}

public struct SwapUsage: Codable, Equatable, Sendable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64

    public init(totalBytes: UInt64, usedBytes: UInt64) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
    }
}

public struct SystemMemorySnapshot: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let totalBytes: UInt64
    public let pageSize: UInt64
    public let freeBytes: UInt64
    public let activeBytes: UInt64
    public let inactiveBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let purgeableBytes: UInt64
    public let fileBackedBytes: UInt64
    public let swap: SwapUsage
    public let pressure: MemoryPressureLevel

    public init(
        timestamp: Date,
        totalBytes: UInt64,
        pageSize: UInt64,
        freeBytes: UInt64,
        activeBytes: UInt64,
        inactiveBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        purgeableBytes: UInt64,
        fileBackedBytes: UInt64,
        swap: SwapUsage,
        pressure: MemoryPressureLevel
    ) {
        self.timestamp = timestamp
        self.totalBytes = totalBytes
        self.pageSize = pageSize
        self.freeBytes = freeBytes
        self.activeBytes = activeBytes
        self.inactiveBytes = inactiveBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.purgeableBytes = purgeableBytes
        self.fileBackedBytes = fileBackedBytes
        self.swap = swap
        self.pressure = pressure
    }
}

public enum SnapshotMath {
    public static func make(
        raw: RawVMStatistics,
        pageSize: UInt64,
        totalBytes: UInt64,
        swap: SwapUsage,
        pressure: MemoryPressureLevel,
        timestamp: Date
    ) -> SystemMemorySnapshot {
        SystemMemorySnapshot(
            timestamp: timestamp,
            totalBytes: totalBytes,
            pageSize: pageSize,
            freeBytes: bytes(for: raw.freePages, pageSize: pageSize),
            activeBytes: bytes(for: raw.activePages, pageSize: pageSize),
            inactiveBytes: bytes(for: raw.inactivePages, pageSize: pageSize),
            wiredBytes: bytes(for: raw.wiredPages, pageSize: pageSize),
            compressedBytes: bytes(for: raw.compressedPages, pageSize: pageSize),
            purgeableBytes: bytes(for: raw.purgeablePages, pageSize: pageSize),
            fileBackedBytes: bytes(for: raw.fileBackedPages, pageSize: pageSize),
            swap: swap,
            pressure: pressure
        )
    }

    private static func bytes(for pages: UInt64, pageSize: UInt64) -> UInt64 {
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? .max : bytes
    }
}
