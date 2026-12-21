import Foundation

/// Служебные спутники фото (AAE/XMP) кладутся рядом с копией: "<имя копии без расширения>.<расширение спутника>".
public enum AttachmentPlacement {
    public struct Result: Equatable, Sendable {
        /// Где спутники оказались (включая уже лежавшие там одинаковые).
        public var placed: [URL] = []
        /// Описания сбоев (по одному на спутник) — для заметки в журнале.
        public var failures: [String] = []
        /// Спутники, которые не удалось поставить к копии (остались на прежнем месте).
        public var unplaced: [URL] = []
    }

    /// Перемещает `attachments` к `copy`. Одинаковый файл, уже лежащий на нужном месте, не дублируется
    /// (повторная выгрузка); другой — не перезаписывается, спутник получает свободное имя.
    public static func place(_ attachments: [URL], nextTo copy: URL, fileManager fm: FileManager = .default) -> Result {
        var result = Result()
        let dir = copy.deletingLastPathComponent()
        let base = copy.deletingPathExtension().lastPathComponent
        for attachment in attachments {
            let ext = attachment.pathExtension
            let wanted = dir.appending(path: ext.isEmpty ? base : "\(base).\(ext)")
            do {
                if fm.fileExists(atPath: wanted.path), try sameContents(wanted, attachment) {
                    try fm.removeItem(at: attachment)
                    result.placed.append(wanted)
                    continue
                }
                let destination = ArchiveLayout.uniqued(wanted, fileManager: fm)
                try fm.moveItem(at: attachment, to: destination)
                result.placed.append(destination)
            } catch {
                result.failures.append("\(attachment.lastPathComponent): \(error.localizedDescription)")
                result.unplaced.append(attachment)
            }
        }
        return result
    }

    private static func sameContents(_ a: URL, _ b: URL) throws -> Bool {
        try Hashing.sha256(fileAt: a) == Hashing.sha256(fileAt: b)
    }
}
