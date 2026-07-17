import Darwin
import Foundation
import MemoryGuardCore
import Testing

@Suite(.serialized)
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

    @Test func samplingDoesNotLeakHostPortSendRights() throws {
        let hostPort = mach_host_self()
        defer { _ = mach_port_deallocate(mach_task_self_, hostPort) }

        let baselineReferences = try #require(sendRightReferences(for: hostPort))
        let sampler: any SystemMemorySampling = LiveSystemMemorySampler()

        for _ in 0..<10 {
            _ = try #require(sampler.sample(at: Date()))
        }

        let finalReferences = try #require(sendRightReferences(for: hostPort))
        #expect(finalReferences == baselineReferences)
    }

    private func sendRightReferences(for port: mach_port_t) -> mach_port_urefs_t? {
        var references: mach_port_urefs_t = 0
        guard mach_port_get_refs(mach_task_self_, port, MACH_PORT_RIGHT_SEND, &references) == KERN_SUCCESS else {
            return nil
        }
        return references
    }
}
