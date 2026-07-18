import Foundation

public protocol HistoryStoring: Sendable {
    func append(_ record: HistoryRecord) throws
    func load(since cutoff: Date) throws -> [HistoryRecord]
    func prune(before cutoff: Date) throws
}
