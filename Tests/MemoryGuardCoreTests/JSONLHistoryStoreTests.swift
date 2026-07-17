import Foundation
@testable import MemoryGuardCore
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

    @Test func concurrentStoresAppendEveryRecordDuringCreateAndExistingFileRaces() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = Date(timeIntervalSince1970: 1_000_000)
        let calendar = utcCalendar

        try await appendConcurrently(to: directory, calendar: calendar, origin: origin, phase: 0)
        try await appendConcurrently(to: directory, calendar: calendar, origin: origin, phase: 1)

        let loaded = try JSONLHistoryStore(directory: directory, calendar: calendar).load(since: origin)
        #expect(loaded.count == 256)
        #expect(Set(loaded.map(\.timestamp)).count == 256)
    }

    @Test func loadAndPruneIgnoreDateNamedSymlinks() throws {
        let directory = try makeTemporaryDirectory()
        let externalDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: externalDirectory)
        }
        let date = Date(timeIntervalSince1970: 1_000_000)
        let externalStore = JSONLHistoryStore(directory: externalDirectory, calendar: utcCalendar)
        try externalStore.append(.point(point(at: date)))
        let target = externalDirectory.appendingPathComponent("1970-01-12.jsonl")
        let symlink = directory.appendingPathComponent("1970-01-12.jsonl")
        try FileManager.default.createSymbolicLink(atPath: symlink.path, withDestinationPath: target.path)
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)

        #expect(try store.load(since: date).isEmpty)
        try store.prune(before: date.addingTimeInterval(86_400))
        #expect(FileManager.default.fileExists(atPath: symlink.path))
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func pruneKeepsCutoffDayAndDeletesOnlyPriorDailyFiles() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)
        let cutoff = utcCalendar.date(from: DateComponents(year: 1970, month: 1, day: 12, hour: 15))!

        try store.append(.point(point(at: cutoff.addingTimeInterval(-60 * 60))))
        try store.append(.point(point(at: cutoff.addingTimeInterval(-24 * 60 * 60))))
        try store.prune(before: cutoff)

        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("1970-01-12.jsonl").path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("1970-01-11.jsonl").path) == false)
    }

    @Test func appendSeparatesValidRecordFromPartialTail() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = Date(timeIntervalSince1970: 1_000_000)
        let file = directory.appendingPathComponent("1970-01-12.jsonl")
        try Data(#"{"kind":"point""#.utf8).write(to: file)
        let record = HistoryRecord.point(point(at: date))
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)

        try store.append(record)

        #expect(try store.load(since: date) == [record])
    }

    @Test func appendRejectsSymlinkWithoutChangingExternalTarget() throws {
        let directory = try makeTemporaryDirectory()
        let externalDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: externalDirectory)
        }
        let target = externalDirectory.appendingPathComponent("external.jsonl")
        let original = Data("external target\n".utf8)
        try original.write(to: target)
        let symlink = directory.appendingPathComponent("1970-01-12.jsonl")
        try FileManager.default.createSymbolicLink(atPath: symlink.path, withDestinationPath: target.path)
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)
        var didThrow = false

        do {
            try store.append(.point(point(at: Date(timeIntervalSince1970: 1_000_000))))
        } catch {
            didThrow = true
        }

        #expect(didThrow)
        #expect(try Data(contentsOf: target) == original)
    }

    @Test func JSONLRoundTripPreservesEventMemoryCategories() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = Date(timeIntervalSince1970: 1_000_000)
        let record = HistoryRecord.event(PressureEvent(
            timestamp: date,
            level: .critical,
            topGroups: [PressureEventGroup(name: "Browser", footprintBytes: 400)],
            footprintGrowthBytes: 100,
            activeBytes: 200,
            wiredBytes: 300,
            compressedBytes: 500,
            swapUsedBytes: 700
        ))
        let store = JSONLHistoryStore(directory: directory, calendar: utcCalendar)

        try store.append(record)

        #expect(try store.load(since: date) == [record])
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
            footprintGrowthBytes: nil,
            activeBytes: 200,
            wiredBytes: 300,
            compressedBytes: 400,
            swapUsedBytes: 500
        )
    }

    private func appendConcurrently(
        to directory: URL,
        calendar: Calendar,
        origin: Date,
        phase: Int
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { tasks in
            for writer in 0..<8 {
                tasks.addTask {
                    let store = JSONLHistoryStore(directory: directory, calendar: calendar)
                    for record in 0..<16 {
                        let timestamp = origin.addingTimeInterval(TimeInterval(phase * 10_000 + writer * 100 + record))
                        try store.append(.point(HistoryPoint(
                            timestamp: timestamp,
                            pressure: .normal,
                            freeBytes: 100,
                            compressedBytes: 200,
                            swapUsedBytes: 300
                        )))
                    }
                }
            }
            try await tasks.waitForAll()
        }
    }
}
