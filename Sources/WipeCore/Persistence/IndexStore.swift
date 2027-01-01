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
        migrator.registerMigration("v2") { db in
            for table in SignatureTable.allCases {
                try db.execute(sql: """
                    CREATE TABLE \(table.rawValue) (
                        id TEXT PRIMARY KEY NOT NULL,
                        stamp TEXT NOT NULL,
                        data BLOB NOT NULL
                    );
                    """)
            }
        }
        try migrator.migrate(queue)
    }

    // MARK: Отпечатки для поиска похожих (см. VisualMatcher.swift)

    enum SignatureTable: String, CaseIterable { case disk = "disk_signature", photo = "photo_signature" }

    /// Построчно: таблица бывает на сотни тысяч файлов, а нужна обычно часть.
    func signatureRows(
        table: SignatureTable, _ visit: (_ id: String, _ stamp: String, _ data: Data) -> Void
    ) throws {
        try queue.read { db in
            let rows = try Row.fetchCursor(db, sql: "SELECT id, stamp, data FROM \(table.rawValue)")
            while let row = try rows.next() { visit(row["id"], row["stamp"], row["data"]) }
        }
    }

    func putSignatures(table: SignatureTable, _ rows: [(id: String, stamp: String, data: Data)]) throws {
        try queue.write { db in
            for row in rows {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO \(table.rawValue) (id, stamp, data) VALUES (?, ?, ?)",
                    arguments: [row.id, row.stamp, row.data])
            }
        }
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
