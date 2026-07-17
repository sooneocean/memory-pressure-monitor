import Darwin
@testable import MemoryGuardCore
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

    @Test func fullPIDBuffersReturnLastValidEntriesAfterRetryLimit() {
        var listCallCount = 0
        let pids = LiveProcessSampler.listAllPIDs { buffer, bufferSize in
            guard let buffer else {
                #expect(bufferSize == 0)
                return 2
            }

            listCallCount += 1
            let capacity = Int(bufferSize) / MemoryLayout<Int32>.stride
            let entries = buffer.assumingMemoryBound(to: Int32.self)
            entries[0] = 41
            entries[1] = 42
            return Int32(capacity)
        }

        #expect(listCallCount == 3)
        #expect(pids == [41, 42])
    }
}
