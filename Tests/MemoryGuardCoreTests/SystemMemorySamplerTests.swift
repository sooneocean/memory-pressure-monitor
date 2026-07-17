import Foundation
import MemoryGuardCore
import Testing

struct SystemMemorySamplerTests {
    @Test func memoryPressureLevelMapsKernelValues() {
        #expect(MemoryPressureLevel(rawKernelValue: 1) == .normal)
        #expect(MemoryPressureLevel(rawKernelValue: 2) == .warning)
        #expect(MemoryPressureLevel(rawKernelValue: 4) == .critical)
        #expect(MemoryPressureLevel(rawKernelValue: 99) == .unknown)
    }

    @Test func snapshotMathBuildsSnapshotFromPageCounters() {
        let snapshot = SnapshotMath.make(
            raw: .init(
                freePages: 2,
                activePages: 3,
                inactivePages: 4,
                wiredPages: 5,
                compressedPages: 6,
                purgeablePages: 1,
                fileBackedPages: 2
            ),
            pageSize: 16_384,
            totalBytes: 16 * 1_024 * 1_024 * 1_024,
            swap: .init(totalBytes: 0, usedBytes: 0),
            pressure: .warning,
            timestamp: Date(timeIntervalSince1970: 100)
        )

        #expect(snapshot.compressedBytes == 98_304)
        #expect(snapshot.pressure == .warning)
    }

    @Test func snapshotMathSaturatesOverflowingPageConversion() {
        let snapshot = SnapshotMath.make(
            raw: .init(
                freePages: UInt64.max,
                activePages: 0,
                inactivePages: 0,
                wiredPages: 0,
                compressedPages: 0,
                purgeablePages: 0,
                fileBackedPages: 0
            ),
            pageSize: 2,
            totalBytes: 0,
            swap: .init(totalBytes: 0, usedBytes: 0),
            pressure: .normal,
            timestamp: Date(timeIntervalSince1970: 0)
        )

        #expect(snapshot.freeBytes == .max)
    }
}
