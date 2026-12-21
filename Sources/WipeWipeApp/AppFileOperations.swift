import Foundation
import WipeCore

extension AppModel {
    /// Читает дерево Documents (лениво, при раскрытии строки). `force` — перечитать после операции,
    /// старое дерево остаётся на экране, пока идёт чтение.
    func loadAppFiles(_ bundleID: String, force: Bool = false) async {
        guard let udid = deviceInfo?.udid, !appFilesLoading.contains(bundleID) else { return }
        if !force, appFileTrees[bundleID] != nil { return }
        appFilesLoading.insert(bundleID)
        defer { appFilesLoading.remove(bundleID) }
        if appFileTrees[bundleID] == nil { appFileTrees[bundleID] = .loading }
        let result: Result<[FileNode], any Error>
        do {
            let fs = try await bridge.appDocuments(udid: udid, bundleID: bundleID)
            result = .success(FileTree.build(try await FileTreeLoader.load(fs)))
        } catch {
            result = .failure(error)
        }
        guard deviceInfo?.udid == udid else { return }
        appFileTrees[bundleID] = AppFileTreeState.after(load: result, previous: appFileTrees[bundleID]) { error in
            error is FileTreeError
                ? "Слишком глубокая вложенность папок (больше \(FileTreeLoader.maxDepth) уровней)"
                : RussianCopy.operationError(error)
        }
    }

    /// Копирует выбранные файлы и папки (в файлы) на Mac со сверкой, ничего не удаляя.
    func exportAppFiles(bundleID: String, nodes: [FileNode]) {
        guard let root = settings.archiveRoot else {
            appOperationResult = AppOperationResult(title: "Выгрузка", message: RussianCopy.chooseArchiveFolder)
            return
        }
        runAppFileOperation(bundleID: bundleID, title: "Выгрузка", status: "Выгружаю файлы") { ops in
            RussianCopy.exportSummary(try await ops.export(nodes, archiveRoot: root))
        }
    }

    /// Удаляет выбранные файлы; с копией — только прошедшие сверку. Папки остаются.
    /// Только на iPhone `udid`, для которого удаление подтвердили: подключён другой — отказ.
    func deleteAppFiles(bundleID: String, nodes: [FileNode], keepCopy: Bool, udid: String) {
        let root = settings.archiveRoot
        runAppFileOperation(bundleID: bundleID, title: "Удаление", status: "Удаляю файлы", confirmedUDID: udid) { ops in
            RussianCopy.deleteFilesSummary(try await ops.delete(nodes, keepCopy: keepCopy, archiveRoot: root))
        }
    }

    /// Одна операция за раз на всё приложение (фото и приложения тоже). Файловая система Documents
    /// открывается один раз на операцию и освобождается в её конце.
    /// `confirmedUDID` — iPhone, для которого операцию подтвердили (удаление): подключён другой — отказ.
    private func runAppFileOperation(
        bundleID: String, title: String, status: String, confirmedUDID: String? = nil,
        _ body: @escaping (AppFileOperations) async throws -> String
    ) {
        guard appOperation == nil, photoOperation == nil else { return }
        guard let journal, let udid = deviceInfo?.udid else {
            appOperationResult = AppOperationResult(
                title: title, message: appOperationsUnavailableReason ?? "iPhone не готов")
            return
        }
        if let confirmedUDID,
           let reason = RussianCopy.deviceChangedReason(confirmedUDID: confirmedUDID, currentUDID: udid) {
            appOperationResult = AppOperationResult(title: title, message: reason)
            return
        }
        let bridge = bridge
        appOperation = status
        appTask = Task {
            let message: String
            do {
                let fs = try await bridge.appDocuments(udid: udid, bundleID: bundleID)
                message = try await body(AppFileOperations(fs: fs, bundleID: bundleID, journal: journal))
            } catch {
                message = RussianCopy.operationError(error)
            }
            // Отмена уже могла прервать эту задачу: перечитывание идёт в свежей, не отменённой.
            await Task {
                await loadAppFiles(bundleID, force: true)
                await loadApps()
            }.value
            await refreshJournal()
            refreshStorageInBackground()   // «свободно» и полоса обзора после операции
            appOperation = nil
            appTask = nil
            appOperationResult = AppOperationResult(title: title, message: message)
        }
    }
}
