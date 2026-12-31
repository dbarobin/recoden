import Foundation
import SQLite3

public struct HistoryEntry: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var source: URL
    public var outputs: [URL]
    public var action: JobAction
    public var status: JobStatus
    public var sourceBytes: Int64
    public var outputBytes: Int64
    public var duration: Double
    public var issue: Issue?

    public init(id: UUID = UUID(), date: Date, source: URL, outputs: [URL], action: JobAction, status: JobStatus, sourceBytes: Int64, outputBytes: Int64, duration: Double, issue: Issue? = nil) {
        self.id = id; self.date = date; self.source = source; self.outputs = outputs; self.action = action; self.status = status
        self.sourceBytes = sourceBytes; self.outputBytes = outputBytes; self.duration = duration; self.issue = issue
    }
    public init(_ job: Job) {
        self.init(date: job.finishedAt ?? Date(), source: job.source, outputs: job.outputs, action: job.action, status: job.status, sourceBytes: job.sourceBytes, outputBytes: job.outputBytes ?? 0, duration: job.duration ?? 0, issue: job.issue)
    }
    /// The share saved, negative if the result is bigger. Nil if it says nothing.
    public var savings: Double? { status == .completed && sourceBytes > 0 && outputBytes > 0 ? 1 - Double(outputBytes) / Double(sourceBytes) : nil }
}

/// The list of past conversions, in one SQLite file on this Mac.
public final class HistoryStore: @unchecked Sendable {
    public struct Failure: Error { public let message: String }
    private let lock = NSLock()
    private var db: OpaquePointer?

    public init(url: URL) throws {
        guard sqlite3_open_v2(url.filePath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open"
            sqlite3_close(db)
            throw Failure(message: message)
        }
        sqlite3_busy_timeout(db, 2000)
        try execute("PRAGMA journal_mode=WAL")
        try execute("CREATE TABLE IF NOT EXISTS history (id TEXT PRIMARY KEY, date REAL NOT NULL, status TEXT NOT NULL, sourceBytes INTEGER NOT NULL, outputBytes INTEGER NOT NULL, duration REAL NOT NULL, details BLOB NOT NULL)")
        try execute("CREATE INDEX IF NOT EXISTS history_date ON history(date)")
    }
    deinit { sqlite3_close(db) }

    private struct Details: Codable { var source: URL; var outputs: [URL]; var action: JobAction; var issue: Issue? }

    private enum Value { case text(String), real(Double), int(Int64), blob(Data) }
    @discardableResult
    private func execute(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) -> Void = { _ in }) throws -> Int {
        try lock.withLock {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
            defer { sqlite3_finalize(statement) }
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, value) in values.enumerated() {
                let position = Int32(index + 1)
                switch value {
                case .text(let text): sqlite3_bind_text(statement, position, text, -1, copy)
                case .real(let number): sqlite3_bind_double(statement, position, number)
                case .int(let number): sqlite3_bind_int64(statement, position, number)
                case .blob(let data): _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32(data.count), copy) }
                }
            }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: row(statement)
                case SQLITE_DONE: return Int(sqlite3_changes(db))
                default: throw Failure(message: String(cString: sqlite3_errmsg(db)))
                }
            }
        }
    }

    public func add(_ entry: HistoryEntry) throws {
        let details = try JSONEncoder().encode(Details(source: entry.source, outputs: entry.outputs, action: entry.action, issue: entry.issue))
        try execute("INSERT OR REPLACE INTO history VALUES (?,?,?,?,?,?,?)", [.text(entry.id.uuidString), .real(entry.date.timeIntervalSince1970), .text(entry.status.rawValue), .int(entry.sourceBytes), .int(entry.outputBytes), .real(entry.duration), .blob(details)])
    }

    /// Newest first. Entries this version cannot read are left out.
    public func all() throws -> [HistoryEntry] {
        var result: [HistoryEntry] = []
        try execute("SELECT id, date, status, sourceBytes, outputBytes, duration, details FROM history ORDER BY date DESC") { row in
            guard let id = sqlite3_column_text(row, 0).flatMap({ UUID(uuidString: String(cString: $0)) }), let status = sqlite3_column_text(row, 2).flatMap({ JobStatus(rawValue: String(cString: $0)) }), let bytes = sqlite3_column_blob(row, 6),
                  let details = try? JSONDecoder().decode(Details.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 6)))) else { return }
            result.append(HistoryEntry(id: id, date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)), source: details.source, outputs: details.outputs, action: details.action, status: status,
                                       sourceBytes: sqlite3_column_int64(row, 3), outputBytes: sqlite3_column_int64(row, 4), duration: sqlite3_column_double(row, 5), issue: details.issue))
        }
        return result
    }

    public func trim(_ limits: Settings.History, now: Date = Date()) throws {
        if limits.maxDays > 0 { try execute("DELETE FROM history WHERE date < ?", [.real(now.timeIntervalSince1970 - Double(limits.maxDays) * 86400)]) }
        if limits.maxItems > 0 { try execute("DELETE FROM history WHERE id NOT IN (SELECT id FROM history ORDER BY date DESC LIMIT ?)", [.int(Int64(limits.maxItems))]) }
    }
    public func remove(_ id: UUID) throws { try execute("DELETE FROM history WHERE id = ?", [.text(id.uuidString)]) }
    public func clear() throws { try execute("DELETE FROM history") }
}
