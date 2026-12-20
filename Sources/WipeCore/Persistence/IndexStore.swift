import Foundation
import GRDB

public final class IndexStore: Sendable {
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

    public static func inMemory() throws -> IndexStore {
        try IndexStore(queue: DatabaseQueue())
    }

    private static func migrate(_ queue: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE photo_analysis (
                    key TEXT PRIMARY KEY NOT NULL,
                    json BLOB NOT NULL,
                    analyzedAt DATETIME NOT NULL
                );
                """)
        }
        try migrator.migrate(queue)
    }

    public func get(_ key: PhotoKey) throws -> PhotoAnalysis? {
        let json: Data? = try queue.read { db in
            try Data.fetchOne(db, sql: "SELECT json FROM photo_analysis WHERE key = ?", arguments: [key.description])
        }
        return try json.map { try JSONDecoder().decode(PhotoAnalysis.self, from: $0) }
    }

    public func put(_ key: PhotoKey, _ a: PhotoAnalysis) throws {
        let json = try JSONEncoder().encode(a)
        try queue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO photo_analysis (key, json, analyzedAt) VALUES (?, ?, ?)",
                arguments: [key.description, json, Date()])
        }
    }

    /// Ключи без записи в индексе, в порядке входного массива.
    public func missing(_ keys: [PhotoKey]) throws -> [PhotoKey] {
        let known: Set<String> = try queue.read { db in
            Set(try String.fetchAll(db, sql: "SELECT key FROM photo_analysis"))
        }
        return keys.filter { !known.contains($0.description) }
    }
}
