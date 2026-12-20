import Foundation
import GRDB

public enum ItemKind: String, Codable, Sendable { case photo, app, appFile }

public enum Outcome: String, Codable, Sendable {
    case deleting, freed, pendingRecentlyDeleted, exportedOnly, failedVerification, failed
}

public struct JournalEntry: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64?
    public let kind: ItemKind
    public let identifier: String
    public let name: String
    public let bytes: Int64
    public let date: Date
    public var copyPath: String?
    public var sha256: String?
    public var outcome: Outcome
    public var note: String?

    public init(
        id: Int64? = nil, kind: ItemKind, identifier: String, name: String, bytes: Int64, date: Date,
        copyPath: String? = nil, sha256: String? = nil, outcome: Outcome, note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.identifier = identifier
        self.name = name
        self.bytes = bytes
        self.date = date
        self.copyPath = copyPath
        self.sha256 = sha256
        self.outcome = outcome
        self.note = note
    }
}

public struct JournalTotals: Equatable, Sendable {
    public let freed: Int64
    public let pending: Int64

    public init(freed: Int64, pending: Int64) {
        self.freed = freed
        self.pending = pending
    }
}

public final class JournalStore: Sendable {
    private let queue: DatabaseQueue

    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        queue = try DatabaseQueue(path: url.path)
        try Self.migrate(queue)
    }

    private init(queue: DatabaseQueue) throws {
        self.queue = queue
        try Self.migrate(queue)
    }

    public static func inMemory() throws -> JournalStore {
        try JournalStore(queue: DatabaseQueue())
    }

    private static func migrate(_ queue: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE journal (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    kind TEXT NOT NULL,
                    identifier TEXT NOT NULL,
                    name TEXT NOT NULL,
                    bytes INTEGER NOT NULL,
                    date DATETIME NOT NULL,
                    copyPath TEXT,
                    sha256 TEXT,
                    outcome TEXT NOT NULL,
                    note TEXT
                );
                CREATE TABLE archived (
                    sha256 TEXT PRIMARY KEY NOT NULL,
                    path TEXT NOT NULL
                );
                """)
        }
        migrator.registerMigration("v2") { db in
            try db.execute(sql: "CREATE INDEX journal_identity ON journal(kind, identifier, date, id)")
        }
        try migrator.migrate(queue)
    }

    public func insert(_ e: JournalEntry) throws -> JournalEntry {
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO journal (kind, identifier, name, bytes, date, copyPath, sha256, outcome, note)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    e.kind.rawValue, e.identifier, e.name, e.bytes, e.date, e.copyPath, e.sha256,
                    e.outcome.rawValue, e.note,
                ])
            var saved = e
            saved.id = db.lastInsertedRowID
            return saved
        }
    }

    public func update(id: Int64, outcome: Outcome, note: String?) throws {
        try queue.write { db in
            try db.execute(
                sql: "UPDATE journal SET outcome = ?, note = ? WHERE id = ?",
                arguments: [outcome.rawValue, note, id])
        }
    }

    public func all() throws -> [JournalEntry] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM journal ORDER BY date DESC, id DESC").map { row in
                JournalEntry(
                    id: row["id"],
                    kind: ItemKind(rawValue: row["kind"]) ?? .photo,
                    identifier: row["identifier"], name: row["name"], bytes: row["bytes"], date: row["date"],
                    copyPath: row["copyPath"], sha256: row["sha256"],
                    outcome: Outcome(rawValue: row["outcome"]) ?? .failed, note: row["note"])
            }
        }
    }

    /// Учитываются только записи `freed`/`pendingRecentlyDeleted`: для каждой пары (kind, identifier) решает
    /// последняя из них (дата, затем id); остальные исходы на итоги не влияют.
    public func totals() throws -> JournalTotals {
        try queue.read { db in
            let sums = try Row.fetchOne(
                db,
                sql: """
                    SELECT
                      COALESCE(SUM(CASE WHEN outcome = 'freed' THEN bytes END), 0) AS freed,
                      COALESCE(SUM(CASE WHEN outcome = 'pendingRecentlyDeleted' THEN bytes END), 0) AS pending
                    FROM journal j
                    WHERE j.outcome IN ('freed', 'pendingRecentlyDeleted') AND NOT EXISTS (
                      SELECT 1 FROM journal n
                      WHERE n.kind = j.kind AND n.identifier = j.identifier
                        AND n.outcome IN ('freed', 'pendingRecentlyDeleted')
                        AND (n.date > j.date OR (n.date = j.date AND n.id > j.id))
                    )
                    """)
            return JournalTotals(freed: sums?["freed"] ?? 0, pending: sums?["pending"] ?? 0)
        }
    }

    /// Запуск приложения: записи, оставшиеся в `.deleting` (процесс прервался), становятся `.failed`. Возвращает их число.
    public func reconcileInterrupted(note: String) throws -> Int {
        try queue.write { db in
            try db.execute(
                sql: "UPDATE journal SET outcome = 'failed', note = ? WHERE outcome = 'deleting'", arguments: [note])
            return db.changesCount
        }
    }

    /// `nil` — все ожидающие очистки записи становятся освобождёнными; дата — только записи старше неё.
    public func markPendingFreed(olderThan: Date?) throws {
        try queue.write { db in
            if let olderThan {
                try db.execute(
                    sql: "UPDATE journal SET outcome = 'freed' WHERE outcome = 'pendingRecentlyDeleted' AND date < ?",
                    arguments: [olderThan])
            } else {
                try db.execute(
                    sql: "UPDATE journal SET outcome = 'freed' WHERE outcome = 'pendingRecentlyDeleted'")
            }
        }
    }

    public func archivedPath(sha256: String) throws -> String? {
        try queue.read { db in
            try String.fetchOne(db, sql: "SELECT path FROM archived WHERE sha256 = ?", arguments: [sha256])
        }
    }

    public func recordArchived(sha256: String, path: String) throws {
        try queue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO archived (sha256, path) VALUES (?, ?)", arguments: [sha256, path])
        }
    }
}
