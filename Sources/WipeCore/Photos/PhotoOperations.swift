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

    /// identifier → спутники в тайнике.
    private let stash = Mutex<[String: [URL]]>([:])

    static let noteAttachmentsFailed = "спутники не перенесены: "
    static let noteAttachmentsSavedIn = "; сохранены в "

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
            freeSpace: { try Self.freeSpace(at: $0) },
            verifyExport: { [self] in try await verifyExport($0, copy: $1) })
    }

    /// Быстрая сверка выгрузки: три куска с iPhone против копии. Куски не прочитались или не сошлись, а путь
    /// в DCIM известен — решает полный SHA-256; пути нет — известен только размер.
    private func verifyExport(_ item: DeletableItem, copy: URL) async throws -> ExportVerification {
        let photo = try photo(item)
        var readable = true
        var same = true
        for range in FileSampling.ranges(size: photo.key.size) {
            let local = try FileSampling.read(copy, range)
            do {
                let remote = try await source.read(
                    photo, offset: range.lowerBound, length: Int(range.upperBound - range.lowerBound))
                same = remote == local
            } catch {
                if stopsEverything(error) { throw error }
                readable = false
            }
            if !readable || !same { break }
        }
        if readable && same { return .verified }
        guard let path = photo.dcimPath else { return readable ? .mismatch("куски файла не совпали") : .sizeOnly }
        do {
            return try await media.sha256(path) == Hashing.sha256(fileAt: copy) ? .verified : .mismatch("SHA-256 не совпал")
        } catch {
            if stopsEverything(error) { throw error }
            return readable ? .mismatch("куски файла не совпали") : .sizeOnly
        }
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

        // Спутник, который не удалось сохранить, — сбой всего элемента: удалять фото без его правок нельзя.
        let rest = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        var kept: [URL] = []
        if !rest.isEmpty {
            let dir = stashDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                for file in rest {
                    let dest = dir.appending(path: file.lastPathComponent)
                    try fm.moveItem(at: file, to: dest)
                    kept.append(dest)
                }
            } catch {
                try? fm.removeItem(at: dir)
                throw error
            }
        }
        let replaced: [URL] = stash.withLock {
            let old = $0[item.identifier] ?? []
            $0[item.identifier] = kept.isEmpty ? nil : kept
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

    static func freeSpace(at url: URL) throws -> Int64 { try archiveFreeSpace(at: url) }

    /// После конвейера: спутники каждого элемента, у которого в журнале (записи с id > `afterID`) есть копия,
    /// ставятся рядом с ней. Остальные (копии нет — фото осталось на iPhone) удаляются вместе с тайником.
    ///
    /// Спутник, который не удалось поставить к копии, не удаляется никогда (фото с iPhone может быть уже
    /// удалено, и это единственная копия правок): он переносится в `rescueDirectory`, а если и это не вышло —
    /// остаётся в тайнике; в запись журнала (исход не меняется) пишется заметка со сбоем и тем, где файл.
    /// Журнал не прочитался — так же: весь тайник переносится в `rescueDirectory` или остаётся на месте.
    /// Возвращает, где лежат неразложенные спутники (nil — всё разложено или раскладывать нечего).
    @discardableResult
    public func placeAttachments(
        journal: JournalStore, afterID: Int64, rescueDirectory: URL,
        readEntries: (() throws -> [JournalEntry])? = nil
    ) -> URL? {
        let fm = FileManager.default
        let taken = stash.withLock { s in
            defer { s = [:] }
            return s
        }
        guard !taken.isEmpty else {
            removeStash()
            return nil
        }
        let entries: [JournalEntry]
        do {
            entries = try (readEntries ?? journal.all)()
        } catch {
            do {
                try fm.createDirectory(at: rescueDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: stashDirectory, to: rescueDirectory)
                removeStash()   // уже пустой родитель тайника
                return rescueDirectory
            } catch {
                return stashDirectory
            }
        }

        var latest: [String: JournalEntry] = [:]
        for e in entries {
            guard let id = e.id, id > afterID, e.copyPath != nil, taken[e.identifier] != nil else { continue }
            if (latest[e.identifier]?.id ?? .min) < id { latest[e.identifier] = e }
        }
        var unplaced: [(entry: JournalEntry, failures: [String])] = []
        var unplacedFiles: [URL] = []
        for (identifier, entry) in latest {
            guard let copyPath = entry.copyPath, let files = taken[identifier] else { continue }
            let result = AttachmentPlacement.place(files, nextTo: URL(filePath: copyPath))
            guard !result.failures.isEmpty else { continue }
            unplaced.append((entry, result.failures))
            unplacedFiles += result.unplaced.filter { fm.fileExists(atPath: $0.path) }
        }
        guard !unplaced.isEmpty else {
            removeStash()
            return nil
        }
        let location = rescue(unplacedFiles, to: rescueDirectory) ? rescueDirectory : stashDirectory
        for (entry, failures) in unplaced {
            guard let id = entry.id else { continue }
            let note = Self.noteAttachmentsFailed + failures.joined(separator: "; ")
                + Self.noteAttachmentsSavedIn + location.path
            try? journal.update(id: id, outcome: entry.outcome, note: entry.note.map { "\($0); \(note)" } ?? note)
        }
        if location == rescueDirectory { removeStash() }
        return location
    }

    /// Переносит файлы тайника (`<тайник>/<UUID>/<имя>`) в `<rescue>/<UUID>/<имя>`. Сбой — уже перенесённые
    /// по возможности возвращаются, результат false (тайник остаётся на месте).
    private func rescue(_ files: [URL], to rescueDirectory: URL) -> Bool {
        let fm = FileManager.default
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in files {
                let dir = rescueDirectory.appending(
                    path: file.deletingLastPathComponent().lastPathComponent, directoryHint: .isDirectory)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = ArchiveLayout.uniqued(dir.appending(path: file.lastPathComponent), fileManager: fm)
                try fm.moveItem(at: file, to: dest)
                moved.append((file, dest))
            }
            return true
        } catch {
            for m in moved { try? fm.moveItem(at: m.to, to: m.from) }
            return false
        }
    }

    /// Тайник и (если пуст) его общий родитель: rmdir не удаляет чужой непустой каталог.
    private func removeStash() {
        try? FileManager.default.removeItem(at: stashDirectory)
        _ = stashDirectory.deletingLastPathComponent().withUnsafeFileSystemRepresentation { $0.map { rmdir($0) } }
    }
}

/// Выгрузка и удаление фото через `SafeDeletePipeline`: выбор расширяется до целых групп (Live Photo),
/// спутники AAE/XMP ложатся рядом с копиями.
@dynamicMemberLookup
public struct PhotoOperationReport: Sendable, Equatable {
    public var pipeline: PipelineReport
    /// Спутники AAE/XMP, которые не удалось разложить рядом с копиями (журнал не прочитался, папки копии нет,
    /// нет прав…): где они лежат.
    public var unplacedAttachments: URL?

    public init(pipeline: PipelineReport, unplacedAttachments: URL? = nil) {
        self.pipeline = pipeline
        self.unplacedAttachments = unplacedAttachments
    }

    public subscript<T>(dynamicMember path: KeyPath<PipelineReport, T>) -> T { pipeline[keyPath: path] }
}

public struct PhotoOperations: Sendable {
    /// Тайник спутников — отдельно от `.wipewipe-tmp`, чтобы его не задела очистка временных файлов;
    /// остатки после сбоя автоматически не удаляются.
    static let stashDirectoryName = ".wipewipe-attachments"
    private let source: any PhotoSource
    private let media: any ReadOnlyRemoteFileSystem
    private let journal: JournalStore
    private let readEntries: @Sendable () throws -> [JournalEntry]

    /// `readEntries` — чтение журнала (по умолчанию `journal.all()`); подменяется в тестах.
    public init(
        source: any PhotoSource, media: any ReadOnlyRemoteFileSystem, journal: JournalStore,
        readEntries: (@Sendable () throws -> [JournalEntry])? = nil
    ) {
        self.source = source
        self.media = media
        self.journal = journal
        self.readEntries = readEntries ?? { try journal.all() }
    }

    public func export(
        _ selection: [PhotoItem], catalog: [PhotoItem], archiveRoot: URL, onProgress: PipelineProgressHandler? = nil
    ) async throws -> PhotoOperationReport {
        try await run(selection, catalog: catalog, archiveRoot: archiveRoot) { pipeline, items in
            try await pipeline.export(items, archiveRoot: archiveRoot, onProgress: onProgress)
        }
    }

    /// Без копии папка архива не нужна (пути копий тогда не используются).
    public func delete(
        _ selection: [PhotoItem], catalog: [PhotoItem], keepCopy: Bool, archiveRoot: URL?,
        onProgress: PipelineProgressHandler? = nil
    ) async throws -> PhotoOperationReport {
        if keepCopy, archiveRoot == nil { throw PhotoOperationError.noArchiveRoot }
        let root = archiveRoot ?? FileManager.default.temporaryDirectory
        return try await run(selection, catalog: catalog, archiveRoot: root) { pipeline, items in
            try await pipeline.delete(items, keepCopy: keepCopy, archiveRoot: root, onProgress: onProgress)
        }
    }

    private func run(
        _ selection: [PhotoItem], catalog: [PhotoItem], archiveRoot: URL,
        _ body: (SafeDeletePipeline, [DeletableItem]) async throws -> PipelineReport
    ) async throws -> PhotoOperationReport {
        let expanded = expandGroups(selection, in: catalog)
        let itemsByID = Dictionary(expanded.map { ($0.key.description, $0) }, uniquingKeysWith: { first, _ in first })
        let adapter = PhotoDeleteAdapter(
            source: source, media: media, itemsByID: itemsByID,
            stashDirectory: archiveRoot.appending(path: Self.stashDirectoryName, directoryHint: .isDirectory)
                .appending(path: UUID().uuidString, directoryHint: .isDirectory))
        let pipeline = SafeDeletePipeline(
            journal: journal, ops: adapter.operations, deletionOutcome: photoDeletionOutcome(source.deletionMode))
        let lastID = try readEntries().compactMap(\.id).max() ?? 0
        let rescue = archiveRoot.appending(path: "Фото/_спутники/\(UUID().uuidString)", directoryHint: .isDirectory)

        func finish() -> URL? {
            adapter.placeAttachments(journal: journal, afterID: lastID, rescueDirectory: rescue, readEntries: readEntries)
        }
        do {
            let report = try await body(pipeline, expanded.map { deletable($0, archiveRoot: archiveRoot) })
            return PhotoOperationReport(pipeline: report, unplacedAttachments: finish())
        } catch {
            if let unplaced = finish() { throw PhotoOperationInterrupted(underlying: error, unplacedAttachments: unplaced) }
            throw error
        }
    }
}

/// Операция прервалась, а спутники AAE/XMP не удалось разложить: в сообщении нужно сказать, где они.
public struct PhotoOperationInterrupted: Error {
    public let underlying: any Error
    public let unplacedAttachments: URL
}
