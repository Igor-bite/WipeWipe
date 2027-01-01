import Foundation
import WipeCore

/// Сводка операции над фото для alert'а.
struct PhotoOperationResult: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

extension AppModel {
    /// Почему выгрузка/удаление недоступны совсем (без журнала конвейер не работает).
    var photoOperationsUnavailableReason: String? {
        journal == nil ? RussianCopy.journalUnavailable : nil
    }

    /// Почему недоступна выгрузка (фото и файлы приложений): журнал или папка архива.
    var exportDisabledReason: String? {
        photoOperationsUnavailableReason ?? copyUnavailableReason
    }

    /// Почему некуда копировать: папка не выбрана или её диск не подключён.
    var copyUnavailableReason: String? {
        guard settings.archiveRoot != nil else { return RussianCopy.chooseArchiveFolder }
        return destination?.problem ?? (archiveCleaning || destination == nil ? "Проверяю папку назначения…" : nil)
    }

    /// Идёт любая операция с iPhone (одновременно — только одна).
    var isBusy: Bool { photoOperation != nil || appOperation != nil }

    /// Скачивает всё выделенное, включая скрытое фильтром.
    func downloadSelection() {
        exportPhotos(photosState.items(photosState.selection.ids))
    }

    /// Открывает подтверждение удаления; удаляется только видимое в текущем фильтре.
    func requestPhotoDeletion() {
        let items = photosState.items(photosState.visibleSelection)
        if !items.isEmpty { photosState.deletion = PhotoDeletionRequest(udid: photosUDID, items: items) }
    }

    /// ⌘. — останавливает операцию, а если её нет — сверку.
    func cancelCurrent() {
        if photoOperation != nil { cancelPhotoOperation() }
        else if appOperation != nil { cancelAppOperation() }
        else if compare.isRunning { compare.reset() }
    }

    /// Копирует выбранное (с целыми группами) в архив со сверкой, ничего не удаляя.
    func exportPhotos(_ selection: [PhotoItem]) {
        guard let root = settings.archiveRoot else {
            photoOperationResult = PhotoOperationResult(title: "Скачивание", message: RussianCopy.chooseArchiveFolder)
            return
        }
        runPhotoOperation(title: "Скачивание", reloadAfter: false) { ops, catalog, onProgress in
            let r = try await ops.export(selection, catalog: catalog, archiveRoot: root, onProgress: onProgress)
            return Self.summary(RussianCopy.exportSummary(r.pipeline), r)
        }
    }

    /// Удаляет выбранное (с целыми группами); с копией — только прошедшее сверку. Каталог перечитывается
    /// в любом исходе, до показа сводки.
    /// Только на iPhone `udid`, для которого удаление подтвердили: подключён другой — отказ.
    func deletePhotos(_ selection: [PhotoItem], keepCopy: Bool, udid: String?) {
        guard let udid, deviceInfo?.udid == udid, photosUDID == udid else {
            photoOperationResult = PhotoOperationResult(
                title: "Удаление",
                message: RussianCopy.deviceChangedReason(confirmedUDID: udid ?? "", currentUDID: deviceInfo?.udid) ?? "iPhone не готов")
            return
        }
        let root = settings.archiveRoot
        runPhotoOperation(title: "Удаление", reloadAfter: true) { ops, catalog, onProgress in
            let r = try await ops.delete(
                selection, catalog: catalog, keepCopy: keepCopy, archiveRoot: root, onProgress: onProgress)
            return Self.summary(RussianCopy.deleteSummary(r.pipeline), r)
        }
    }

    /// Сводка + где лежат неразложенные спутники, если их не удалось разложить рядом с копиями.
    private static func summary(_ text: String, _ r: PhotoOperationReport) -> String {
        r.unplacedAttachments.map { "\(text)\n\(RussianCopy.attachmentsNotPlaced(at: $0))" } ?? text
    }

    func cancelPhotoOperation() {
        photoTask?.cancel()
    }

    private func runPhotoOperation(
        title: String, reloadAfter: Bool,
        _ body: @escaping (PhotoOperations, [PhotoItem], @escaping PipelineProgressHandler) async throws -> String
    ) {
        guard photoOperation == nil, appOperation == nil else { return }
        guard let journal, let backend = currentPhotoBackend else {
            photoOperationResult = PhotoOperationResult(
                title: title, message: photoOperationsUnavailableReason ?? "iPhone не готов")
            return
        }
        let ops = PhotoOperations(source: backend.source, media: backend.media, journal: journal)
        let catalog = photos
        photoOperation = title
        // Сверка и копирование мешали бы друг другу: сверка начнётся заново после операции.
        if compare.isRunning {
            compare.reset()
            comparePending = true
        }
        let copies = CopiedFiles(catalog)
        photoTask = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: title)
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let message: String
            do {
                message = try await body(ops, catalog) { progress in
                    await copies.add(progress)
                    await self.showCopyProgress(progress)
                }
            } catch {
                message = RussianCopy.interruptedExport(error, copied: reloadAfter ? 0 : copies.urls.count)
            }
            photoProgress = nil
            if reloadAfter { await loadPhotos() }
            await refreshJournal()
            refreshStorageInBackground()   // «свободно» и полоса обзора после операции
            photoOperation = nil
            photoTask = nil
            compare.markDownloaded(copies.urls)
            // Иначе следующее «Скачать» качало бы то же самое ещё раз.
            if !reloadAfter { photosState.deselect(downloaded: Set(copies.urls.keys)) }
            refreshFolders()   // место на диске изменилось
            if comparePending { startCompare() }
            photoOperationResult = PhotoOperationResult(title: title, message: message)
        }
    }

    private func showCopyProgress(_ progress: PipelineProgress) {
        if photoOperation != nil { photoProgress = progress }
    }
}

/// Файлы, которые операция уже сохранила на диск.
@MainActor
private final class CopiedFiles {
    private let keys: [String: PhotoKey]
    private(set) var urls: [PhotoKey: URL] = [:]

    init(_ catalog: [PhotoItem]) {
        keys = Dictionary(catalog.map { ($0.key.description, $0.key) }, uniquingKeysWith: { a, _ in a })
    }

    func add(_ progress: PipelineProgress) {
        guard let id = progress.copiedID, let path = progress.copiedPath, let key = keys[id] else { return }
        urls[key] = URL(filePath: path)
    }
}
