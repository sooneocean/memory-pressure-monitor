import Darwin
import MemoryGuardCore
import Testing

@Suite(.serialized)
struct LiveProcessSamplerTests {
    @Test func currentProcessHasNativeIdentityAndFootprint() throws {
        let sampler: any ProcessSampling = LiveProcessSampler()

        let samples = sampler.sampleCurrentUserProcesses()

        let current = try #require(samples.first { $0.pid == getpid() })
        #expect(current.userID == getuid())
        #expect(current.startTime != nil)
        #expect(try #require(current.footprintBytes) > 0)
    }
}
