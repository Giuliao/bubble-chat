import Foundation
import SQLite3

struct FeedState: Codable, Sendable {
    var title = ""
    var initialized = false
    var validators = FeedValidators()
    var next = Date.distantPast
    var failures = 0
    var checked: Date?
}

struct StoredDigest: Codable, Sendable {
    var digest: RSSDigest
    var target: String?
}

/// Used exclusively by RSSWorker. Mutations that advance the fetch or delivery cursor are atomic.
final class RSSStore {
    private var handle: OpaquePointer?
    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle); throw FeedError.database
        }
        do {
            sqlite3_busy_timeout(handle, 2_000)
            try execute("CREATE TABLE IF NOT EXISTS sources (id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS articles (id TEXT PRIMARY KEY, payload TEXT NOT NULL, state INTEGER NOT NULL, digest TEXT)")
            try execute("CREATE INDEX IF NOT EXISTS article_queue ON articles(state)")
            try execute("CREATE TABLE IF NOT EXISTS digests (id TEXT PRIMARY KEY, payload TEXT NOT NULL, delivered INTEGER NOT NULL DEFAULT 0, date REAL NOT NULL)")
        } catch { sqlite3_close(handle); handle = nil; throw error }
    }
    deinit { if let handle { sqlite3_close(handle) } }

    private func statement<T>(_ sql: String, _ args: [String], _ body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw FeedError.database }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in args.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(i + 1), value, -1, transient) == SQLITE_OK else { throw FeedError.database }
        }
        return try body(stmt)
    }
    private func execute(_ sql: String, _ args: [String] = []) throws {
        try statement(sql, args) { guard sqlite3_step($0) == SQLITE_DONE else { throw FeedError.database } }
    }
    private func rows<T: Decodable>(_ type: T.Type, _ sql: String, _ args: [String] = []) throws -> [T] {
        try statement(sql, args) { stmt in
            var result: [T] = []
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { return result }
                guard code == SQLITE_ROW, let value = sqlite3_column_text(stmt, 0) else { throw FeedError.database }
                result.append(try JSONDecoder().decode(type, from: Data(String(cString: value).utf8)))
            }
        }
    }
    private func encode<T: Encodable>(_ value: T) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try body(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }

    func state(_ feed: UUID) throws -> FeedState {
        try rows(FeedState.self, "SELECT payload FROM sources WHERE id=?", [feed.uuidString]).first ?? FeedState()
    }
    func put(_ state: FeedState, feed: UUID) throws {
        try execute("INSERT OR REPLACE INTO sources VALUES (?, ?)", [feed.uuidString, try encode(state)])
    }
    func ingest(_ articles: [FeedArticle], state: FeedState, feed: UUID, baseline: Bool) throws {
        try transaction {
            for article in articles {
                // Keep a lightweight identity even when article bodies are not needed for the baseline.
                if baseline { try execute("INSERT OR IGNORE INTO articles VALUES (?, '{}', 2, NULL)", [article.id]) }
                else { try execute("INSERT OR IGNORE INTO articles VALUES (?, ?, 0, NULL)", [article.id, try encode(article)]) }
            }
            try put(state, feed: feed)
        }
    }
    func pending(feeds: Set<UUID>) throws -> [FeedArticle] {
        guard !feeds.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: feeds.count).joined(separator: ",")
        return try rows(FeedArticle.self, "SELECT payload FROM articles WHERE state=0 AND json_extract(payload,'$.feedID') IN (\(placeholders)) ORDER BY rowid LIMIT 24", feeds.map(\.uuidString))
    }
    func pendingDigest() throws -> StoredDigest? {
        try rows(StoredDigest.self, "SELECT payload FROM digests WHERE delivered=0 ORDER BY date LIMIT 1").first
    }
    func historyIndex() throws -> [RSSHistoryEntry] {
        try rows(RSSHistoryEntry.self, "SELECT json_object('id', id, 'created', json_extract(payload,'$.digest.created'), 'deliveredUnixTime', date, 'count', json_array_length(payload,'$.digest.articles'), 'headline', substr(json_extract(payload,'$.digest.summary'),1,100)) FROM digests WHERE delivered=1 ORDER BY date DESC")
    }
    func detail(_ id: UUID) throws -> RSSDigest? {
        try rows(StoredDigest.self, "SELECT payload FROM digests WHERE delivered=1 AND id=?", [id.uuidString]).first?.digest
    }
    func stage(_ digest: RSSDigest) throws {
        try transaction {
            let id = digest.id.uuidString
            try execute("INSERT INTO digests (id,payload,date) VALUES (?,?,?)", [id, try encode(StoredDigest(digest: digest)), String(digest.created.timeIntervalSince1970)])
            for article in digest.articles { try execute("UPDATE articles SET state=1,digest=? WHERE id=? AND state=0", [id, article.id]) }
        }
    }
    func bind(_ record: StoredDigest, target: String) throws -> StoredDigest {
        var record = record; record.target = target
        try execute("UPDATE digests SET payload=? WHERE id=? AND delivered=0", [try encode(record), record.digest.id.uuidString]); return record
    }
    func finish(_ id: UUID, at: Date) throws {
        try transaction {
            try execute("UPDATE digests SET delivered=1,date=? WHERE id=?", [String(at.timeIntervalSince1970), id.uuidString])
            try execute("UPDATE articles SET state=2,payload='{}' WHERE digest=?", [id.uuidString])
        }
    }
    func lastDelivery() throws -> Date? {
        try rows(Double.self, "SELECT date FROM digests WHERE delivered=1 ORDER BY date DESC LIMIT 1").first.map(Date.init(timeIntervalSince1970:))
    }
}

public struct RSSHistoryEntry: Identifiable, Decodable, Sendable {
    public let id: UUID
    public let created: Date
    private let deliveredUnixTime: TimeInterval
    public var deliveredAt: Date { Date(timeIntervalSince1970: deliveredUnixTime) }
    public let count: Int
    public let headline: String
}
