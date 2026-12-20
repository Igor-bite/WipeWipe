import Foundation
import Synchronization

public enum PhotoOperationError: Error, Equatable, Sendable {
    /// С копией нужна папка архива.
    case noArchiveRoot
    /// Элемента нет в выбранном каталоге.
    case unknownItem(String)
    /// Файл не сопоставлен с DCIM — повторное чтение для сверки невозможно.
    case noDCIMPath(String)
}

/// Элемент конвейера для фото: identifier = `key.description`, копия — `Фото/ГГГГ/ММ/<имя>`.
public func deletable(_ item: PhotoItem, archiveRoot: URL) -> DeletableItem {
    DeletableItem(
        kind: .photo, identifier: item.key.description, name: item.key.name, bytes: item.key.size,
        groupID: item.groupID,
        archiveURL: ArchiveLayout.photoURL(root: archiveRoot, name: item.key.name, created: item.key.created))
}

/// Чем считается удалённое фото: при «Недавно удалённых» место ещё не освобождено.
public func photoDeletionOutcome(_ mode: DeletionMode) -> Outcome {
    mode == .recentlyDeleted ? .pendingRecentlyDeleted : .freed
}

/// `DeleteOperations` поверх `PhotoSource` (скачивание, удаление) и DCIM только для чтения (сверка).
///
/// `PhotoSource.download` кладёт рядом с оригиналом спутники AAE/XMP; конвейер про них не знает, поэтому
/// адаптер прячет их в собственный `stashDirectory`, а `placeAttachments` после конвейера ставит их рядом
/// с копиями из журнала.
public final class PhotoDeleteAdapter: Sendable {
    private let source: any PhotoSource
    private let media: any ReadOnlyRemoteFileSystem
    private let itemsByID: [String: PhotoItem]
    private let stashDirectory: URL

    private struct Stash {
        var files: [String: [URL]] = [:]
        var failures: [String: [String]] = [:]
    }
    private let stash = Mutex(Stash())

    static let noteAttachmentsFailed = "спутники не перенесены: "

    public init(
        source: any PhotoSource, media: any ReadOnlyRemoteFileSystem, itemsByID: [String: PhotoItem],
        stashDirectory: URL
    ) {
        self.source = source
        self.media = media
        self.itemsByID = itemsByID
        self.stashDirectory = stashDirectory
    }

    public var operations: DeleteOperations {
        DeleteOperations(
            download: { [self] in try await download($0, to: $1) },
            remoteSHA256: { [self] in try await remoteSHA256($0) },
            delete: { [self] in try await delete($0) },
            freeSpace: { try Self.freeSpace(at: $0) })
    }

    private func photo(_ item: DeletableItem) throws -> PhotoItem {
        guard let p = itemsByID[item.identifier] else { throw PhotoOperationError.unknownItem(item.name) }
        return p
    }

    /// Своя новая папка рядом с `target` (тот же том — перемещение без копирования); главный файл → `target`,
    /// остальное (спутники) → тайник.
    private func download(_ item: DeletableItem, to target: URL) async throws {
        let photo = try photo(item)
        let fm = FileManager.default
        let work = target.deletingLastPathComponent().appending(path: "download-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let main = try await source.download(photo, to: work)
        try fm.moveItem(at: main, to: target)

        let rest = (try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var kept: [URL] = []
        var failures: [String] = []
        if !rest.isEmpty {
            let dir = stashDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            for file in rest {
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    let dest = dir.appending(path: file.lastPathComponent)
                    try fm.moveItem(at: file, to: dest)
                    kept.append(dest)
                } catch {
                    failures.append("\(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        let replaced: [URL] = stash.withLock {
            let old = $0.files[item.identifier] ?? []
            $0.files[item.identifier] = kept
            $0.failures[item.identifier] = failures.isEmpty ? nil : failures
            return old
        }
        for url in replaced { try? fm.removeItem(at: url) }
    }

    private func remoteSHA256(_ item: DeletableItem) async throws -> String {
        let photo = try photo(item)
        guard let path = photo.dcimPath else { throw PhotoOperationError.noDCIMPath(photo.key.name) }
        return try await media.sha256(path)
    }

    /// Ошибка — только если ничего не удалено; неизвестные identifier просто не попадают в результат.
    private func delete(_ items: [DeletableItem]) async throws -> Set<String> {
        let photos = items.compactMap { itemsByID[$0.identifier] }
        guard !photos.isEmpty else {
            throw PhotoOperationError.unknownItem(items.first?.name ?? "")
        }
        return Set(try await source.delete(photos).map(\.description))
    }

    static func freeSpace(at url: URL) throws -> Int64 {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// После конвейера: спутники каждого элемента, у которого в журнале (записи с id > `afterID`) есть копия,
    /// ставятся рядом с ней; сбой — заметка в той же записи (исход не меняется). Тайник удаляется.
    public func placeAttachments(journal: JournalStore, afterID: Int64) {
        let taken = stash.withLock { s -> Stash in
            defer { s = Stash() }
            return s
        }
        defer { try? FileManager.default.removeItem(at: stashDirectory) }
        let identifiers = Set(taken.files.keys).union(taken.failures.keys)
        guard !identifiers.isEmpty, let entries = try? journal.all() else { return }

        var latest: [String: JournalEntry] = [:]
        for e in entries {
            guard let id = e.id, id > afterID, e.copyPath != nil, identifiers.contains(e.identifier) else { continue }
            if (latest[e.identifier]?.id ?? .min) < id { latest[e.identifier] = e }
        }
        for (identifier, entry) in latest {
            guard let copyPath = entry.copyPath, let id = entry.id else { continue }
            var failures = taken.failures[identifier] ?? []
            let files = taken.files[identifier] ?? []
            if !files.isEmpty {
                failures += AttachmentPlacement.place(files, nextTo: URL(filePath: copyPath)).failures
            }
            guard !failures.isEmpty else { continue }
            let note = Self.noteAttachmentsFailed + failures.joined(separator: "; ")
            try? journal.update(id: id, outcome: entry.outcome, note: entry.note.map { "\($0); \(note)" } ?? note)
        }
    }
}

/// Выгрузка и удаление фото через `SafeDeletePipeline`: выбор расширяется до целых групп (Live Photo),
/// спутники AAE/XMP ложатся рядом с копиями.
public struct PhotoOperations: Sendable {
    private let source: any PhotoSource
    private let media: any ReadOnlyRemoteFileSystem
    private let journal: JournalStore

    public init(source: any PhotoSource, media: any ReadOnlyRemoteFileSystem, journal: JournalStore) {
        self.source = source
        self.media = media
        self.journal = journal
    }

    public func export(_ selection: [PhotoItem], catalog: [PhotoItem], archiveRoot: URL) async throws -> PipelineReport {
        try await run(selection, catalog: catalog, archiveRoot: archiveRoot) { pipeline, items in
            try await pipeline.export(items, archiveRoot: archiveRoot)
        }
    }

    /// Без копии папка архива не нужна (пути копий тогда не используются).
    public func delete(
        _ selection: [PhotoItem], catalog: [PhotoItem], keepCopy: Bool, archiveRoot: URL?
    ) async throws -> PipelineReport {
        if keepCopy, archiveRoot == nil { throw PhotoOperationError.noArchiveRoot }
        let root = archiveRoot ?? FileManager.default.temporaryDirectory
        return try await run(selection, catalog: catalog, archiveRoot: root) { pipeline, items in
            try await pipeline.delete(items, keepCopy: keepCopy, archiveRoot: root)
        }
    }

    private func run(
        _ selection: [PhotoItem], catalog: [PhotoItem], archiveRoot: URL,
        _ body: (SafeDeletePipeline, [DeletableItem]) async throws -> PipelineReport
    ) async throws -> PipelineReport {
        let expanded = expandGroups(selection, in: catalog)
        let itemsByID = Dictionary(expanded.map { ($0.key.description, $0) }, uniquingKeysWith: { first, _ in first })
        let tempRoot = archiveRoot.appending(path: SafeDeletePipeline.tempDirectoryName, directoryHint: .isDirectory)
        let adapter = PhotoDeleteAdapter(
            source: source, media: media, itemsByID: itemsByID,
            stashDirectory: tempRoot.appending(path: "attachments-\(UUID().uuidString)", directoryHint: .isDirectory))
        let pipeline = SafeDeletePipeline(
            journal: journal, ops: adapter.operations, deletionOutcome: photoDeletionOutcome(source.deletionMode))
        let lastID = try journal.all().compactMap(\.id).max() ?? 0

        func finish() {
            adapter.placeAttachments(journal: journal, afterID: lastID)
            // rmdir не удаляет непустой каталог (параллельный прогон конвейера).
            _ = tempRoot.withUnsafeFileSystemRepresentation { $0.map { rmdir($0) } }
        }
        do {
            let report = try await body(pipeline, expanded.map { deletable($0, archiveRoot: archiveRoot) })
            finish()
            return report
        } catch {
            finish()
            throw error
        }
    }
}
