import Foundation

/// Файл Documents → элемент конвейера: identifier = `<bundleID>:<путь>`, копия — `Файлы/<bundleID>/…`.
public func appFileDeletable(_ file: FileNode, bundleID: String, archiveRoot: URL) -> DeletableItem {
    DeletableItem(
        kind: .appFile, identifier: "\(bundleID):\(file.path)", name: file.name, bytes: file.size, groupID: nil,
        archiveURL: ArchiveLayout.appFileURL(root: archiveRoot, bundleID: bundleID, remotePath: file.path))
}

/// `DeleteOperations` поверх файловой системы Documents; путь файла берётся из identifier после `<bundleID>:`.
/// `delete` возвращает действительно удалённые; ошибка — только если не удалено ничего.
public func appFileDeleteOperations(fs: any RemoteFileSystem) -> DeleteOperations {
    @Sendable func path(_ item: DeletableItem) -> String {
        guard let i = item.identifier.firstIndex(of: ":") else { return item.identifier }
        return String(item.identifier[item.identifier.index(after: i)...])
    }
    return DeleteOperations(
        download: { item, target in try await fs.download(path(item), to: target) },
        remoteSHA256: { item in try await fs.sha256(path(item)) },
        delete: { items in
            var removed = Set<String>()
            var firstError: (any Error)?
            for item in items {
                do {
                    try await fs.remove(path(item))
                    removed.insert(item.identifier)
                } catch is CancellationError {
                    if removed.isEmpty { throw CancellationError() }
                    break
                } catch {
                    firstError = firstError ?? error
                }
            }
            if removed.isEmpty, let firstError { throw firstError }
            return removed
        },
        freeSpace: { try archiveFreeSpace(at: $0) })
}

/// Свободное место тома папки архива (создаёт её при необходимости).
/// `.max` — диск этого не сообщает. Папка не создаётся: её отсутствие означает, что диск отключён.
public func archiveFreeSpace(at url: URL) throws -> Int64 {
    try SafeDeletePipeline.requireFolder(url)
    // Свежий URL: значения ресурсов кэшируются в нём самом.
    let values = try URL(filePath: url.path).resourceValues(
        forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
    return usableFreeSpace(
        important: values.volumeAvailableCapacityForImportantUsage, plain: values.volumeAvailableCapacity) ?? .max
}

/// «Важное» место (с учётом очищаемого) macOS считает только для своих APFS-дисков; для exFAT и сетевых
/// отдаёт 0 или ничего — тогда берётся обычное свободное место.
/// nil — диск не сообщает, сколько места: это не повод отказать в копировании.
func usableFreeSpace(important: Int64?, plain: Int?) -> Int64? {
    if let important, important > 0 { return important }
    return plain.map(Int64.init)
}

/// Выгрузка и удаление файлов Documents одного приложения через `SafeDeletePipeline`.
/// Выбор (файлы и папки) разворачивается в файлы; папки не удаляются.
public struct AppFileOperations: Sendable {
    private let fs: any RemoteFileSystem
    private let bundleID: String
    private let journal: JournalStore

    public init(fs: any RemoteFileSystem, bundleID: String, journal: JournalStore) {
        self.fs = fs
        self.bundleID = bundleID
        self.journal = journal
    }

    public func export(_ selection: [FileNode], archiveRoot: URL) async throws -> PipelineReport {
        try await pipeline().export(items(selection, archiveRoot: archiveRoot), archiveRoot: archiveRoot)
    }

    /// Без копии папка архива не нужна.
    public func delete(_ selection: [FileNode], keepCopy: Bool, archiveRoot: URL?) async throws -> PipelineReport {
        if keepCopy, archiveRoot == nil { throw PhotoOperationError.noArchiveRoot }
        let root = archiveRoot ?? FileManager.default.temporaryDirectory
        return try await pipeline().delete(items(selection, archiveRoot: root), keepCopy: keepCopy, archiveRoot: root)
    }

    private func pipeline() -> SafeDeletePipeline {
        // У файлов приложений нет «Недавно удалённых»: место освобождается сразу.
        SafeDeletePipeline(journal: journal, ops: appFileDeleteOperations(fs: fs), deletionOutcome: .freed)
    }

    private func items(_ selection: [FileNode], archiveRoot: URL) -> [DeletableItem] {
        FileTree.files(under: selection).map { appFileDeletable($0, bundleID: bundleID, archiveRoot: archiveRoot) }
    }
}
