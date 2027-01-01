import Foundation

public struct DeletableItem: Sendable, Hashable {
    public let kind: ItemKind
    public let identifier: String
    public let name: String
    public let bytes: Int64
    /// Элементы с одинаковым непустым `groupID` удаляются только вместе (Live Photo, RAW+JPEG…).
    public let groupID: String?
    /// Желаемый путь копии, уже из `ArchiveLayout`.
    public let archiveURL: URL

    public init(kind: ItemKind, identifier: String, name: String, bytes: Int64, groupID: String?, archiveURL: URL) {
        self.kind = kind
        self.identifier = identifier
        self.name = name
        self.bytes = bytes
        self.groupID = groupID
        self.archiveURL = archiveURL
    }
}

/// Итог быстрой сверки выгруженной копии (без удаления с iPhone).
public enum ExportVerification: Sendable, Equatable {
    case verified
    /// Прочитать файл на iPhone повторно нельзя: совпал только размер.
    case sizeOnly
    case mismatch(String)
}

/// Ход копирования: сколько элементов и байт обработано; `copiedID`/`copiedPath` — только что сохранённая копия.
public struct PipelineProgress: Sendable, Equatable {
    public var done = 0
    public var total = 0
    public var bytesDone: Int64 = 0
    public var bytesTotal: Int64 = 0
    public var copiedID: String?
    public var copiedPath: String?

    public init() {}

    init(items: [DeletableItem]) {
        total = items.count
        bytesTotal = items.reduce(0) { $0 + max(0, $1.bytes) }
    }

    mutating func finish(_ item: DeletableItem, copy: String?) {
        done += 1
        bytesDone += max(0, item.bytes)
        (copiedID, copiedPath) = (copy == nil ? nil : item.identifier, copy)
    }
}

public typealias PipelineProgressHandler = @Sendable (PipelineProgress) async -> Void

public struct DeleteOperations: Sendable {
    /// Скачать элемент в указанный файл.
    public var download: @Sendable (DeletableItem, URL) async throws -> Void
    /// SHA-256 повторного чтения с телефона.
    public var remoteSHA256: @Sendable (DeletableItem) async throws -> String
    /// Удалить элементы; вернуть identifier действительно удалённых.
    public var delete: @Sendable ([DeletableItem]) async throws -> Set<String>
    /// Свободное место на томе архива; папки нет — ошибка.
    public var freeSpace: @Sendable (URL) throws -> Int64
    /// Быстрая сверка копии при выгрузке без удаления; nil — полный SHA-256, как перед удалением.
    public var verifyExport: (@Sendable (DeletableItem, URL) async throws -> ExportVerification)?

    public init(
        download: @escaping @Sendable (DeletableItem, URL) async throws -> Void,
        remoteSHA256: @escaping @Sendable (DeletableItem) async throws -> String,
        delete: @escaping @Sendable ([DeletableItem]) async throws -> Set<String>,
        freeSpace: @escaping @Sendable (URL) throws -> Int64,
        verifyExport: (@Sendable (DeletableItem, URL) async throws -> ExportVerification)? = nil
    ) {
        self.download = download
        self.remoteSHA256 = remoteSHA256
        self.delete = delete
        self.freeSpace = freeSpace
        self.verifyExport = verifyExport
    }
}

public enum PipelineError: Error, Equatable {
    case insufficientSpace(needed: Int64, available: Int64)
    /// Папки архива нет: диск отключён или папка удалена. Сами мы её не создаём.
    case archiveRootUnavailable(String)
}

public struct PipelineReport: Sendable, Equatable {
    public var deleted: [String]
    public var exportedOnly: [String]
    public var failedVerification: [String]
    public var failed: [String]
    /// Выгруженные, у которых сверен только размер (входят и в `exportedOnly`).
    public var sizeOnly: [String] = []

    public init(deleted: [String] = [], exportedOnly: [String] = [], failedVerification: [String] = [], failed: [String] = []) {
        self.deleted = deleted
        self.exportedOnly = exportedOnly
        self.failedVerification = failedVerification
        self.failed = failed
    }
}

/// Копия → сверка (размер + SHA-256 повторного чтения) → журнал → удаление.
/// С копией удаляется только прошедшее сверку; группа удаляется целиком или не удаляется вовсе.
public struct SafeDeletePipeline: Sendable {
    static let tempDirectoryName = ".wipewipe-tmp"
    static let noteInterrupted = "прервано"
    static let noteCancelled = "отменено"
    static let noteGroupNotVerified = "группа не прошла сверку"
    static let noteSizeOnly = "сверен только размер"

    private let journal: JournalStore
    private let ops: DeleteOperations
    private let deletionOutcome: Outcome

    /// `deletionOutcome`: `.freed` или `.pendingRecentlyDeleted`.
    public init(journal: JournalStore, ops: DeleteOperations, deletionOutcome: Outcome) {
        self.journal = journal
        self.ops = ops
        self.deletionOutcome = deletionOutcome
    }

    /// Копирует и сверяет элементы, ничего не удаляя. Каждый результат пишется в журнал.
    /// Отключение iPhone или диска останавливает выгрузку ошибкой; готовые копии остаются.
    public func export(
        _ items: [DeletableItem], archiveRoot: URL, onProgress: PipelineProgressHandler? = nil
    ) async throws -> PipelineReport {
        let items = Self.uniqueByIdentifier(items)
        try checkFreeSpace(for: items, archiveRoot: archiveRoot)
        let temp = try TempArea(archiveRoot: archiveRoot)
        defer { temp.remove() }

        var outcomes: [String: Outcome] = [:]
        var sizeOnly: [String] = []
        var progress = PipelineProgress(items: items)
        await onProgress?(progress)
        for item in items {
            try Task.checkCancellation()
            switch try await copyAndVerify(item, into: temp.url, archiveRoot: archiveRoot, forExport: true) {
            case .verified(let copy):
                try log(item, copy: copy, outcome: .exportedOnly, note: copy.sizeOnly ? Self.noteSizeOnly : nil)
                outcomes[item.identifier] = .exportedOnly
                if copy.sizeOnly { sizeOnly.append(item.identifier) }
                progress.finish(item, copy: copy.path)
            case .rejected(let outcome, let note):
                try log(item, copy: nil, outcome: outcome, note: note)
                outcomes[item.identifier] = outcome
                progress.finish(item, copy: nil)
            }
            await onProgress?(progress)
        }
        var result = report(items, outcomes)
        result.sizeOnly = sizeOnly
        return result
    }

    /// `onProgress` — ход копирования (с копией).
    public func delete(
        _ items: [DeletableItem], keepCopy: Bool, archiveRoot: URL, onProgress: PipelineProgressHandler? = nil
    ) async throws -> PipelineReport {
        let items = Self.uniqueByIdentifier(items)
        var outcomes: [String: Outcome] = [:]
        var copies: [String: ArchivedCopy] = [:]
        let deletable: [DeletableItem]

        if keepCopy {
            try checkFreeSpace(for: items, archiveRoot: archiveRoot)
            let temp = try TempArea(archiveRoot: archiveRoot)
            defer { temp.remove() }
            var progress = PipelineProgress(items: items)
            await onProgress?(progress)
            do {
                for item in items {
                    try Task.checkCancellation()
                    switch try await copyAndVerify(item, into: temp.url, archiveRoot: archiveRoot, forExport: false) {
                    case .verified(let copy):
                        copies[item.identifier] = copy
                        progress.finish(item, copy: copy.path)
                    case .rejected(let outcome, let note):
                        try log(item, copy: nil, outcome: outcome, note: note)
                        outcomes[item.identifier] = outcome
                        progress.finish(item, copy: nil)
                    }
                    await onProgress?(progress)
                }
            } catch {
                // Уже сделанные копии остаются в архиве — отмечаем их в журнале как выгруженные.
                let note = error is CancellationError ? Self.noteCancelled : Self.noteInterrupted
                for item in items { if let copy = copies[item.identifier] {
                    _ = try? log(item, copy: copy, outcome: .exportedOnly, note: note)
                } }
                throw error
            }

            // Атомарность групп: хоть один участник не прошёл — группа не удаляется.
            let brokenGroups = Set(items.filter { copies[$0.identifier] == nil }.compactMap(\.groupID))
            for item in items {
                guard let group = item.groupID, brokenGroups.contains(group),
                      let copy = copies.removeValue(forKey: item.identifier) else { continue }
                try log(item, copy: copy, outcome: .exportedOnly, note: Self.noteGroupNotVerified)
                outcomes[item.identifier] = .exportedOnly
            }
            deletable = items.filter { copies[$0.identifier] != nil }
        } else {
            deletable = items
        }

        try await deleteUnits(Self.units(deletable), copies: copies, keepCopy: keepCopy, outcomes: &outcomes)
        return report(items, outcomes)
    }

    /// Один элемент на identifier (первое вхождение): одно фото может прийти из нескольких находок.
    static func uniqueByIdentifier(_ items: [DeletableItem]) -> [DeletableItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.identifier).inserted }
    }

    // MARK: - Deletion

    /// Группы в порядке первого появления; элементы без `groupID` — по одному.
    static func units(_ items: [DeletableItem]) -> [[DeletableItem]] {
        var units: [[DeletableItem]] = []
        var groupIndex: [String: Int] = [:]
        for item in items {
            if let group = item.groupID {
                if let i = groupIndex[group] {
                    units[i].append(item)
                } else {
                    groupIndex[group] = units.count
                    units.append([item])
                }
            } else {
                units.append([item])
            }
        }
        return units
    }

    /// Одна единица — один вызов `ops.delete`; журнал `.deleting` пишется до вызова.
    private func deleteUnits(
        _ units: [[DeletableItem]], copies: [String: ArchivedCopy], keepCopy: Bool, outcomes: inout [String: Outcome]
    ) async throws {
        var next = 0
        var inFlight: [(item: DeletableItem, row: Int64)] = []
        do {
            while next < units.count {
                try Task.checkCancellation()
                let unit = units[next]
                next += 1
                for item in unit {   // по одному, чтобы при сбое журнала уже вставленные строки закрылись в catch
                    inFlight.append((item, try log(item, copy: copies[item.identifier], outcome: .deleting, note: nil)))
                }
                let deleted = try await ops.delete(unit)
                let finished = inFlight
                inFlight = []
                for (item, row) in finished {
                    let outcome = deleted.contains(item.identifier) ? deletionOutcome : .failed
                    try journal.update(id: row, outcome: outcome, note: nil)
                    outcomes[item.identifier] = outcome
                }
            }
        } catch {
            let cancelled = error is CancellationError
            for (item, row) in inFlight {
                try? journal.update(id: row, outcome: .failed, note: cancelled ? Self.noteCancelled : "\(error)")
                outcomes[item.identifier] = .failed
            }
            for item in units[next...].joined() {
                if cancelled {
                    // Отмена: необработанное не трогали; если копия уже есть — это выгрузка.
                    if keepCopy, let copy = copies[item.identifier] {
                        _ = try? log(item, copy: copy, outcome: .exportedOnly, note: Self.noteCancelled)
                    }
                } else {
                    _ = try? log(item, copy: copies[item.identifier], outcome: .failed, note: Self.noteInterrupted)
                }
            }
            throw error
        }
    }

    // MARK: - Copy and verification

    struct ArchivedCopy: Sendable {
        let path: String
        let sha256: String
        var sizeOnly = false
    }

    enum CopyResult {
        case verified(ArchivedCopy)
        case rejected(Outcome, note: String)
    }

    /// Скачать во временный файл → размер == `bytes` → SHA-256 копии == SHA-256 повторного чтения →
    /// в архив (без перезаписи; уже лежащая копия с тем же SHA-256 переиспользуется).
    /// Сверка до перемещения: неподтверждённая копия в архив не попадает.
    /// `forExport` — удаления не будет: годится быстрая сверка `verifyExport`, а отключение iPhone
    /// останавливает всё (иначе каждый следующий файл «не удался» бы по очереди).
    private func copyAndVerify(
        _ item: DeletableItem, into tempDir: URL, archiveRoot: URL, forExport: Bool
    ) async throws -> CopyResult {
        try Self.requireFolder(archiveRoot)
        do {
            let result = try await copyAndVerifyOnce(item, into: tempDir, archiveRoot: archiveRoot, forExport: forExport)
            // Сбой из-за отключённого диска — не сбой этого файла.
            if case .rejected = result { try Self.requireFolder(archiveRoot) }
            return result
        } catch let error as CopyFailure {
            try Self.requireFolder(archiveRoot)
            if forExport, stopsEverything(error.underlying) { throw error.underlying }
            return .rejected(.failed, note: "копирование: \(error.underlying)")
        }
    }

    private struct CopyFailure: Error { let underlying: any Error }

    static func requireFolder(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw PipelineError.archiveRootUnavailable(url.path) }
    }

    private func copyAndVerifyOnce(
        _ item: DeletableItem, into tempDir: URL, archiveRoot: URL, forExport: Bool
    ) async throws -> CopyResult {
        let fm = FileManager.default
        let ext = item.archiveURL.pathExtension
        let tmp = tempDir.appending(path: ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)")
        defer { try? fm.removeItem(at: tmp) }

        do {
            try await ops.download(item, tmp)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CopyFailure(underlying: error)
        }

        let size: Int64
        let localSHA: String
        do {
            size = (try fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? -1
            localSHA = try Hashing.sha256(fileAt: tmp)
        } catch {
            return .rejected(.failed, note: "чтение копии: \(error)")
        }
        guard size == item.bytes else {
            return .rejected(.failedVerification, note: "размер копии \(size) ≠ \(item.bytes)")
        }

        var sizeOnly = false
        if forExport, let verify = ops.verifyExport {
            let verdict: ExportVerification
            do { verdict = try await verify(item, tmp) } catch is CancellationError { throw CancellationError() } catch {
                throw CopyFailure(underlying: error)
            }
            switch verdict {
            case .verified: break
            case .sizeOnly: sizeOnly = true
            case .mismatch(let note): return .rejected(.failedVerification, note: note)
            }
        } else {
            let remoteSHA: String
            do {
                remoteSHA = try await ops.remoteSHA256(item)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .rejected(.failedVerification, note: "повторное чтение: \(error)")
            }
            guard remoteSHA.lowercased() == localSHA.lowercased() else {
                return .rejected(.failedVerification, note: "SHA-256 не совпал")
            }
        }

        do {
            // Копия на другом диске не заменяет копию в выбранной папке.
            if let existing = try journal.archivedPath(sha256: localSHA),
               Self.isInside(existing, folder: archiveRoot),
               Self.isIntactCopy(at: existing, bytes: item.bytes, sha256: localSHA) {
                return .verified(ArchivedCopy(path: existing, sha256: localSHA, sizeOnly: sizeOnly))
            }
            try fm.createDirectory(at: item.archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let destination = ArchiveLayout.uniqued(item.archiveURL, fileManager: fm)
            // Копия должна пережить выдернутый диск: перед удалением с iPhone — и мимо кэша самого диска.
            try flushToDisk(tmp, full: !forExport)
            try fm.moveItem(at: tmp, to: destination)   // не перезаписывает: при занятом пути бросает
            // Каталоги умеют сбрасывать не все файловые системы.
            try? flushToDisk(destination.deletingLastPathComponent(), full: !forExport)
            try journal.recordArchived(sha256: localSHA, path: destination.path)
            return .verified(ArchivedCopy(path: destination.path, sha256: localSHA, sizeOnly: sizeOnly))
        } catch {
            return .rejected(.failed, note: "сохранение копии: \(error)")
        }
    }

    static func isInside(_ path: String, folder: URL) -> Bool {
        URL(filePath: path).resolvingSymlinksInPath().path
            .hasPrefix(folder.resolvingSymlinksInPath().path + "/")
    }

    /// Уже лежащая копия переиспользуется, только если это обычный файл нужного размера с тем же SHA-256.
    /// Иначе (удалена, заменена каталогом, изменена) — делается новая копия; старый файл не трогаем.
    static func isIntactCopy(at path: String, bytes: Int64, sha256: String) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.size] as? NSNumber)?.int64Value == bytes,
              let sha = try? Hashing.sha256(fileAt: URL(filePath: path))
        else { return false }
        return sha == sha256
    }

    // MARK: - Helpers

    /// Нужно ⌈сумма × 1.05⌉; проверяется до любого скачивания.
    private func checkFreeSpace(for items: [DeletableItem], archiveRoot: URL) throws {
        let total = items.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        let needed = total + (total + 19) / 20
        let available = try ops.freeSpace(archiveRoot)
        if available < needed { throw PipelineError.insufficientSpace(needed: needed, available: available) }
    }

    @discardableResult
    private func log(_ item: DeletableItem, copy: ArchivedCopy?, outcome: Outcome, note: String?) throws -> Int64 {
        let saved = try journal.insert(JournalEntry(
            kind: item.kind, identifier: item.identifier, name: item.name, bytes: item.bytes, date: Date(),
            copyPath: copy?.path, sha256: copy?.sha256, outcome: outcome, note: note))
        return saved.id ?? -1
    }

    private func report(_ items: [DeletableItem], _ outcomes: [String: Outcome]) -> PipelineReport {
        var r = PipelineReport()
        var seen = Set<String>()
        for item in items where seen.insert(item.identifier).inserted {
            switch outcomes[item.identifier] {
            case .freed?, .pendingRecentlyDeleted?: r.deleted.append(item.identifier)
            case .exportedOnly?: r.exportedOnly.append(item.identifier)
            case .failedVerification?: r.failedVerification.append(item.identifier)
            case .failed?: r.failed.append(item.identifier)
            case .deleting?, nil: break
            }
        }
        return r
    }

    /// `<archiveRoot>/.wipewipe-tmp/<UUID>/` — тот же том, что и архив (атомарное перемещение).
    private struct TempArea {
        let url: URL

        init(archiveRoot: URL) throws {
            try SafeDeletePipeline.requireFolder(archiveRoot)
            url = archiveRoot.appending(path: SafeDeletePipeline.tempDirectoryName).appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
            // rmdir атомарно и не удаляет непустой каталог (параллельный прогон).
            _ = url.deletingLastPathComponent().withUnsafeFileSystemRepresentation { path in
                path.map { rmdir($0) }
            }
        }
    }
}
