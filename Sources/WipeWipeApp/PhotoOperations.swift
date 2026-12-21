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
        photoOperationsUnavailableReason ?? (settings.archiveRoot == nil ? RussianCopy.chooseArchiveFolder : nil)
    }

    /// Копирует выбранное (с целыми группами) в архив со сверкой, ничего не удаляя.
    func exportPhotos(_ selection: [PhotoItem]) {
        guard let root = settings.archiveRoot else {
            photoOperationResult = PhotoOperationResult(title: "Выгрузка", message: RussianCopy.chooseArchiveFolder)
            return
        }
        runPhotoOperation(title: "Выгрузка", reloadAfter: false) { ops, catalog in
            let r = try await ops.export(selection, catalog: catalog, archiveRoot: root)
            return Self.summary(RussianCopy.exportSummary(r.pipeline), r)
        }
    }

    /// Удаляет выбранное (с целыми группами); с копией — только прошедшее сверку. Каталог перечитывается
    /// в любом исходе, до показа сводки.
    func deletePhotos(_ selection: [PhotoItem], keepCopy: Bool) {
        let root = settings.archiveRoot
        runPhotoOperation(title: "Удаление", reloadAfter: true) { ops, catalog in
            let r = try await ops.delete(selection, catalog: catalog, keepCopy: keepCopy, archiveRoot: root)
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
        _ body: @escaping (PhotoOperations, [PhotoItem]) async throws -> String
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
        photoTask = Task {
            let message: String
            do {
                message = try await body(ops, catalog)
            } catch {
                message = RussianCopy.operationError(error)
            }
            if reloadAfter { await loadPhotos() }
            await refreshJournal()
            refreshStorageInBackground()   // «свободно» и полоса обзора после операции
            photoOperation = nil
            photoTask = nil
            photoOperationResult = PhotoOperationResult(title: title, message: message)
        }
    }
}
