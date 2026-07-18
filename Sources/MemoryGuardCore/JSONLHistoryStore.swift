import Foundation
import Darwin

public struct JSONLHistoryStore: HistoryStoring {
    private let directory: URL
    private let calendar: Calendar

    public init() {
        self.init(
            directory: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/MemoryGuard/History", isDirectory: true),
            calendar: .current
        )
    }

    init(directory: URL, calendar: Calendar) {
        self.directory = directory
        self.calendar = calendar
    }

    public func append(_ record: HistoryRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent(fileName(for: record.timestamp))
        let data = try encoder().encode(record) + Data([0x0A])
        let fileDescriptor = try openForAppending(fileURL.path)
        defer { _ = Darwin.close(fileDescriptor) }

        try lock(fileDescriptor)
        defer { _ = flock(fileDescriptor, LOCK_UN) }
        try appendLineBoundaryIfNeeded(fileDescriptor)
        try writeAll(data, to: fileDescriptor)
    }

    public func load(since: Date) throws -> [HistoryRecord] {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return []
        }

        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        var records: [HistoryRecord] = []
        let decoder = decoder()
        for file in files.filter(isHistoryFile).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let data = try Data(contentsOf: file)
            for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                guard let record = try? decoder.decode(HistoryRecord.self, from: Data(line)), record.timestamp >= since else {
                    continue
                }
                records.append(record)
            }
        }
        return records.sorted { $0.timestamp < $1.timestamp }
    }

    public func prune(before cutoff: Date) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return
        }

        let cutoffDay = calendar.startOfDay(for: cutoff)
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard isHistoryFile(file), let fileDate = date(fromFileName: file.lastPathComponent), fileDate < cutoffDay else {
                continue
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    private func isHistoryFile(_ file: URL) -> Bool {
        guard date(fromFileName: file.lastPathComponent) != nil,
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true else {
            return false
        }
        return true
    }

    private func openForAppending(_ path: String) throws -> Int32 {
        while true {
            let fileDescriptor = Darwin.open(
                path,
                O_CREAT | O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
            if fileDescriptor >= 0 {
                return fileDescriptor
            }
            let code = errno
            guard code == EINTR else {
                throw POSIXFailure(operation: "open", errno: code)
            }
        }
    }

    private func appendLineBoundaryIfNeeded(_ fileDescriptor: Int32) throws {
        let endOffset = try seek(fileDescriptor, offset: 0, from: SEEK_END)
        guard endOffset > 0 else {
            return
        }

        _ = try seek(fileDescriptor, offset: -1, from: SEEK_END)
        var finalByte: UInt8 = 0
        while true {
            let count = Darwin.read(fileDescriptor, &finalByte, 1)
            if count == 1 {
                break
            }
            if count == 0 {
                throw POSIXFailure(operation: "read", errno: EIO)
            }
            let code = errno
            guard code == EINTR else {
                throw POSIXFailure(operation: "read", errno: code)
            }
        }

        if finalByte != 0x0A {
            try writeAll(Data([0x0A]), to: fileDescriptor)
        }
    }

    private func seek(_ fileDescriptor: Int32, offset: off_t, from whence: Int32) throws -> off_t {
        while true {
            let result = Darwin.lseek(fileDescriptor, offset, whence)
            if result >= 0 {
                return result
            }
            let code = errno
            guard code == EINTR else {
                throw POSIXFailure(operation: "lseek", errno: code)
            }
        }
    }

    private func lock(_ fileDescriptor: Int32) throws {
        while flock(fileDescriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else {
                throw POSIXFailure(operation: "flock", errno: code)
            }
        }
    }

    private func writeAll(_ data: Data, to fileDescriptor: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard var pointer = rawBuffer.baseAddress else {
                return
            }
            var remaining = rawBuffer.count
            while remaining > 0 {
                let written = Darwin.write(fileDescriptor, pointer, remaining)
                if written > 0 {
                    pointer = pointer.advanced(by: written)
                    remaining -= written
                    continue
                }
                let code = errno
                guard written == -1, code == EINTR else {
                    throw POSIXFailure(operation: "write", errno: code)
                }
            }
        }
    }

    private func fileName(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d.jsonl", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private func date(fromFileName fileName: String) -> Date? {
        guard fileName.hasSuffix(".jsonl") else {
            return nil
        }
        let stem = String(fileName.dropLast(".jsonl".count))
        let parts = stem.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.iso8601Formatter().string(from: date))
        }
        return encoder
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = Self.iso8601Formatter().date(from: value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date")
            }
            return date
        }
        return decoder
    }

    private static func iso8601Formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}

private struct POSIXFailure: Error, LocalizedError {
    let operation: String
    let errno: Int32

    var errorDescription: String? {
        "\(operation) failed with errno \(errno): \(String(cString: Darwin.strerror(errno)))"
    }
}
