import Darwin
import Foundation

public protocol SystemMemorySampling: Sendable {
    func sample(at timestamp: Date) -> SystemMemorySnapshot?
}

public struct LiveSystemMemorySampler: SystemMemorySampling {
    public init() {}

    public func sample(at timestamp: Date = Date()) -> SystemMemorySnapshot? {
        guard let rawStatistics = readVMStatistics(), let pageSize = readPageSize() else {
            return nil
        }

        return SnapshotMath.make(
            raw: rawStatistics,
            pageSize: pageSize,
            totalBytes: ProcessInfo.processInfo.physicalMemory,
            swap: readSwapUsage(),
            pressure: readPressureLevel(),
            timestamp: timestamp
        )
    }

    private func readVMStatistics() -> RawVMStatistics? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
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

    private func readPageSize() -> UInt64? {
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return nil
        }
        return UInt64(pageSize)
    }

    private func readSwapUsage() -> SwapUsage {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size

        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return SwapUsage(totalBytes: 0, usedBytes: 0)
        }

        return SwapUsage(totalBytes: usage.xsu_total, usedBytes: usage.xsu_used)
    }

    private func readPressureLevel() -> MemoryPressureLevel {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size

        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0 else {
            return .unknown
        }

        return MemoryPressureLevel(rawKernelValue: value)
    }
}
