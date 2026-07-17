import Foundation
import MemoryGuardCore
import Testing

struct JSONLHistoryStoreTests {
    @Test func loadSkipsCorruptMiddleLineAndFiltersByRecordTimestamp() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)
        let date = Date(timeIntervalSince1970: 1_000_000)
        let oldRecord = HistoryRecord.point(point(at: date.addingTimeInterval(-86_401)))
        let firstRecord = HistoryRecord.point(point(at: date))
        let finalRecord = HistoryRecord.event(event(at: date.addingTimeInterval(1)))

        try store.append(oldRecord)
        try store.append(firstRecord)
        let file = directory.appendingPathComponent("1970-01-12.jsonl")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n".utf8))
        try handle.close()
        try store.append(finalRecord)

        let loaded = try store.load(since: date)
        #expect(loaded == [firstRecord, finalRecord])
    }

    @Test func pruneRemovesOnlyFilesDatedBeforeCutoff() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)
        let cutoff = Date(timeIntervalSince1970: 1_000_000)
        let expired = HistoryRecord.point(point(at: cutoff.addingTimeInterval(-172_800)))
        let retained = HistoryRecord.point(point(at: cutoff))

        try store.append(expired)
        try store.append(retained)
        try store.prune(before: cutoff.addingTimeInterval(-86_400))

        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("1970-01-10.jsonl").path) == false)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("1970-01-12.jsonl").path))
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("JSONLHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func point(at timestamp: Date) -> HistoryPoint {
        HistoryPoint(
            timestamp: timestamp,
            pressure: .normal,
            freeBytes: 100,
            compressedBytes: 200,
            swapUsedBytes: 300
        )
    }

    private func event(at timestamp: Date) -> PressureEvent {
        PressureEvent(
            timestamp: timestamp,
            level: .critical,
            topGroups: [],
            footprintGrowthBytes: nil
        )
    }
}
