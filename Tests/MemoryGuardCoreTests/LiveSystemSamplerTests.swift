import Foundation
import MemoryGuardCore
import Testing

struct LiveSystemSamplerTests {
    @Test func liveSampleUsesNativeSystemMemoryValues() throws {
        let sampler: any SystemMemorySampling = LiveSystemMemorySampler()
        let snapshot = try #require(sampler.sample(at: Date()))
        let saneLimit = snapshot.totalBytes * 2

        #expect(snapshot.totalBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(snapshot.pageSize > 0)
        #expect(snapshot.freeBytes <= saneLimit)
        #expect(snapshot.activeBytes <= saneLimit)
        #expect(snapshot.inactiveBytes <= saneLimit)
        #expect(snapshot.wiredBytes <= saneLimit)
        #expect(snapshot.compressedBytes <= saneLimit)
        #expect(snapshot.purgeableBytes <= saneLimit)
        #expect(snapshot.fileBackedBytes <= saneLimit)
        #expect(snapshot.swap.totalBytes <= saneLimit)
        #expect(snapshot.swap.usedBytes <= saneLimit)
        #expect(MemoryPressureLevel.allCases.contains(snapshot.pressure))
    }
}
