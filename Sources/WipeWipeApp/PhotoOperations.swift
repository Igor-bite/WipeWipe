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

    /// Почему недоступна выгрузка: журнал или папка архива.
    var photoExportDisabledReason: String? {
        photoOperationsUnavailableReason ?? (settings.archiveRoot == nil ? RussianCopy.chooseArchiveFolder : nil)
    }

    /// Копирует выбранное (с целыми группами) в архив со сверкой, ничего не удаляя.
    func exportPhotos(_ selection: [PhotoItem]) {
        guard let root = settings.archiveRoot else {
            photoOperationResult = PhotoOperationResult(title: "Выгрузка", message: RussianCopy.chooseArchiveFolder)
            return
        }
        runPhotoOperation(title: "Выгрузка", reloadAfter: false) { ops, catalog in
            RussianCopy.exportSummary(try await ops.export(selection, catalog: catalog, archiveRoot: root))
        }
    }

    /// Удаляет выбранное (с целыми группами); с копией — только прошедшее сверку. Каталог перечитывается
    /// в любом исходе, до показа сводки.
    func deletePhotos(_ selection: [PhotoItem], keepCopy: Bool) {
        let root = settings.archiveRoot
        runPhotoOperation(title: "Удаление", reloadAfter: true) { ops, catalog in
            RussianCopy.deleteSummary(
                try await ops.delete(selection, catalog: catalog, keepCopy: keepCopy, archiveRoot: root))
        }
    }

    func cancelPhotoOperation() {
        photoTask?.cancel()
    }

    private func runPhotoOperation(
        title: String, reloadAfter: Bool,
        _ body: @escaping (PhotoOperations, [PhotoItem]) async throws -> String
    ) {
        guard photoOperation == nil else { return }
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
            photoOperation = nil
            photoTask = nil
            photoOperationResult = PhotoOperationResult(title: title, message: message)
        }
    }
}
