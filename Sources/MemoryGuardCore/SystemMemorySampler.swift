import Darwin
import Foundation

public protocol SystemMemorySampling: Sendable {
    func sample(at timestamp: Date) -> SystemMemorySnapshot?
}

public struct LiveSystemMemorySampler: SystemMemorySampling {
    public init() {}

    public func sample(at timestamp: Date = Date()) -> SystemMemorySnapshot? {
        let hostPort = mach_host_self()
        defer { _ = mach_port_deallocate(mach_task_self_, hostPort) }

        guard
            let rawStatistics = readVMStatistics(hostPort: hostPort),
            let pageSize = readPageSize(hostPort: hostPort),
            let totalBytes = readTotalMemory(),
            let swap = readSwapUsage(),
            let pressure = readPressureLevel()
        else {
            return nil
        }

        return SnapshotMath.make(
            raw: rawStatistics,
            pageSize: pageSize,
            totalBytes: totalBytes,
            swap: swap,
            pressure: pressure,
            timestamp: timestamp
        )
    }

    private func readVMStatistics(hostPort: mach_port_t) -> RawVMStatistics? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        return RawVMStatistics(
            freePages: UInt64(statistics.free_count),
            activePages: UInt64(statistics.active_count),
            inactivePages: UInt64(statistics.inactive_count),
            wiredPages: UInt64(statistics.wire_count),
            compressedPages: UInt64(statistics.compressor_page_count),
            purgeablePages: UInt64(statistics.purgeable_count),
            fileBackedPages: UInt64(statistics.external_page_count)
        )
    }

    private func readPageSize(hostPort: mach_port_t) -> UInt64? {
        var pageSize: vm_size_t = 0
        guard host_page_size(hostPort, &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return nil
        }
        return UInt64(pageSize)
    }

    private func readTotalMemory() -> UInt64? {
        var totalBytes: UInt64 = 0
        var size = MemoryLayout<UInt64>.size

        guard
            sysctlbyname("hw.memsize", &totalBytes, &size, nil, 0) == 0,
            size == MemoryLayout<UInt64>.size,
            totalBytes > 0
        else {
            return nil
        }

        return totalBytes
    }

    private func readSwapUsage() -> SwapUsage? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size

        guard
            sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0,
            size == MemoryLayout<xsw_usage>.size
        else {
            return nil
        }

        return SwapUsage(totalBytes: usage.xsu_total, usedBytes: usage.xsu_used)
    }

    private func readPressureLevel() -> MemoryPressureLevel? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size

        guard
            sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0,
            size == MemoryLayout<Int32>.size
        else {
            return nil
        }

        return MemoryPressureLevel(rawKernelValue: value)
    }
}
