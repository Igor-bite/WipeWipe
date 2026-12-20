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
        guard let json else { return nil }
        let a = try JSONDecoder().decode(PhotoAnalysis.self, from: json)
        return a.version == ImagePrimitives.analysisVersion ? a : nil
    }

    /// Актуальные по версии записи для `keys` одним чтением; неизвестные и устаревшие пропускаются.
    public func analyses(for keys: [PhotoKey]) throws -> [PhotoKey: PhotoAnalysis] {
        let wanted = Dictionary(keys.map { ($0.description, $0) }, uniquingKeysWith: { a, _ in a })
        let rows: [(String, Data)] = try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT key, json FROM photo_analysis").compactMap { row in
                let key: String = row["key"]
                return wanted[key] == nil ? nil : (key, row["json"])
            }
        }
        let decoder = JSONDecoder()
        var result: [PhotoKey: PhotoAnalysis] = [:]
        for (key, json) in rows {
            guard let k = wanted[key], let a = try? decoder.decode(PhotoAnalysis.self, from: json),
                a.version == ImagePrimitives.analysisVersion
            else { continue }
            result[k] = a
        }
        return result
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
        // Устаревшие по версии записи считаются отсутствующими и будут проанализированы заново.
        let known: Set<String> = try queue.read { db in
            var result = Set<String>()
            for row in try Row.fetchAll(db, sql: "SELECT key, json FROM photo_analysis") {
                let json: Data = row["json"]
                if (try? JSONDecoder().decode(PhotoAnalysis.self, from: json))?.version
                    == ImagePrimitives.analysisVersion
                {
                    result.insert(row["key"])
                }
            }
            return result
        }
        return keys.filter { !known.contains($0.description) }
    }
}
