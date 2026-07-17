import Foundation

public struct JSONLHistoryStore {
    private let directory: URL
    private var calendar: Calendar

    public init(
        directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoryGuard/history", isDirectory: true),
        calendar: Calendar = .current
    ) {
        self.directory = directory
        self.calendar = calendar
    }

    public func append(_ record: HistoryRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent(fileName(for: record.timestamp))
        let data = try encoder().encode(record) + Data([0x0A])

        if !FileManager.default.fileExists(atPath: fileURL.path) {
            guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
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
        for file in files.filter({ $0.pathExtension == "jsonl" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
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

        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard let fileDate = date(fromFileName: file.lastPathComponent), fileDate < cutoff else {
                continue
            }
            try FileManager.default.removeItem(at: file)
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
