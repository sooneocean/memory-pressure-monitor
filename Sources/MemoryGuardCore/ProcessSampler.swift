import Darwin
import Foundation

public protocol ProcessSampling: Sendable {
    func sampleCurrentUserProcesses() throws -> [ProcessSample]
}

public enum ProcessSamplingError: Error, Equatable, Sendable {
    case listPIDsFailed
}

public struct LiveProcessSampler: ProcessSampling {
    private static let pathBufferSize = Int(MAXPATHLEN) * 4
    private static let maximumListAttempts = 3

    public init() {}

    public func sampleCurrentUserProcesses() throws -> [ProcessSample] {
        let currentUID = getuid()

        return try listAllPIDs().compactMap { pid in
            sample(pid: pid, currentUID: currentUID)
        }
        .sorted { $0.pid < $1.pid }
    }

    private func listAllPIDs() throws -> [Int32] {
        try Self.listAllPIDs(using: proc_listallpids)
    }

    static func listAllPIDs(
        using listPIDs: (UnsafeMutableRawPointer?, Int32) -> Int32
    ) throws -> [Int32] {
        let estimatedCount = listPIDs(nil, 0)
        guard estimatedCount >= 0 else {
            throw ProcessSamplingError.listPIDsFailed
        }
        guard estimatedCount > 0 else {
            return []
        }

        let maximumCapacity = Int(Int32.max) / MemoryLayout<Int32>.stride
        var capacity = min(Int(estimatedCount) + 64, maximumCapacity)
        var lastValidPIDs: [Int32] = []

        for _ in 0..<Self.maximumListAttempts {
            var pids = [Int32](repeating: 0, count: capacity)
            let bufferSize = capacity * MemoryLayout<Int32>.stride
            let result = pids.withUnsafeMutableBytes { bytes in
                listPIDs(bytes.baseAddress, Int32(bufferSize))
            }
            guard result >= 0 else {
                throw ProcessSamplingError.listPIDsFailed
            }

            let returnedCount = min(Int(result), capacity)
            let validPIDs = Array(pids.prefix(returnedCount)).filter { $0 > 0 }
            lastValidPIDs = validPIDs
            if returnedCount < capacity {
                return validPIDs
            }

            let (doubled, overflow) = capacity.multipliedReportingOverflow(by: 2)
            guard !overflow, capacity < maximumCapacity else {
                return validPIDs
            }
            capacity = min(doubled, maximumCapacity)
        }

        return lastValidPIDs
    }

    private func sample(pid: Int32, currentUID: UInt32) -> ProcessSample? {
        guard
            let initialInfo = readBSDInfo(pid: pid),
            initialInfo.pbi_uid == currentUID
        else {
            return nil
        }

        let path = readPath(pid: pid) ?? ""
        let footprint = readFootprint(pid: pid)

        guard
            let finalInfo = readBSDInfo(pid: pid),
            finalInfo.pbi_pid == initialInfo.pbi_pid,
            finalInfo.pbi_uid == initialInfo.pbi_uid,
            finalInfo.pbi_start_tvsec == initialInfo.pbi_start_tvsec,
            finalInfo.pbi_start_tvusec == initialInfo.pbi_start_tvusec
        else {
            return nil
        }

        return ProcessSample(
            pid: Int32(bitPattern: initialInfo.pbi_pid),
            parentPID: Int32(bitPattern: initialInfo.pbi_ppid),
            userID: initialInfo.pbi_uid,
            name: processName(from: initialInfo),
            executablePath: path,
            footprintBytes: footprint,
            startTime: startTime(from: initialInfo)
        )
    }

    private func readBSDInfo(pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let expectedSize = MemoryLayout<proc_bsdinfo>.size
        let bytesRead = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, pointer, Int32(expectedSize))
        }
        guard bytesRead == expectedSize else {
            return nil
        }
        return info
    }

    private func readPath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Self.pathBufferSize)
        let bytesRead = buffer.withUnsafeMutableBytes { bytes in
            proc_pidpath(pid, bytes.baseAddress, UInt32(bytes.count))
        }
        guard bytesRead > 0, bytesRead < buffer.count else {
            return nil
        }

        let path = buffer.withUnsafeBufferPointer { pointer -> String in
            decodeCString(pointer, maximumLength: Int(bytesRead))
        }
        return path
    }

    private func readFootprint(pid: Int32) -> UInt64? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else {
            return nil
        }
        return usage.ri_phys_footprint
    }

    private func processName(from info: proc_bsdinfo) -> String {
        var mutableInfo = info
        let registeredName = decodeTupleCString(&mutableInfo.pbi_name)
        if !registeredName.isEmpty {
            return registeredName
        }
        return decodeTupleCString(&mutableInfo.pbi_comm)
    }

    private func startTime(from info: proc_bsdinfo) -> Date? {
        guard info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else {
            return nil
        }
        let seconds = Double(info.pbi_start_tvsec)
        let microseconds = Double(info.pbi_start_tvusec) / 1_000_000
        let interval = seconds + microseconds
        guard interval.isFinite else {
            return nil
        }
        return Date(timeIntervalSince1970: interval)
    }

    private func decodeTupleCString<T>(_ value: inout T) -> String {
        withUnsafePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) {
                let buffer = UnsafeBufferPointer(start: $0, count: MemoryLayout<T>.size)
                return decodeCString(buffer, maximumLength: buffer.count)
            }
        }
    }

    private func decodeCString(
        _ buffer: UnsafeBufferPointer<CChar>,
        maximumLength: Int
    ) -> String {
        let safeLength = min(maximumLength, buffer.count)
        let end = buffer.prefix(safeLength).firstIndex(of: 0) ?? safeLength
        let bytes = buffer[..<end].map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
