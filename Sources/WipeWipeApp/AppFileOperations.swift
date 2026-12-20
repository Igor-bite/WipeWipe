import Foundation
import WipeCore

/// Состояние дерева Documents одного приложения.
enum AppFileTreeState: Equatable {
    case loading
    case loaded([FileNode])
    case failed(String)
}

extension AppModel {
    /// Читает дерево Documents (лениво, при раскрытии строки). `force` — перечитать после операции,
    /// старое дерево остаётся на экране, пока идёт чтение.
    func loadAppFiles(_ bundleID: String, force: Bool = false) async {
        guard let udid = deviceInfo?.udid, !appFilesLoading.contains(bundleID) else { return }
        if !force, appFileTrees[bundleID] != nil { return }
        appFilesLoading.insert(bundleID)
        defer { appFilesLoading.remove(bundleID) }
        if appFileTrees[bundleID] == nil { appFileTrees[bundleID] = .loading }
        do {
            let fs = try await bridge.appDocuments(udid: udid, bundleID: bundleID)
            let entries = try await FileTreeLoader.load(fs)
            guard deviceInfo?.udid == udid else { return }
            appFileTrees[bundleID] = .loaded(FileTree.build(entries))
        } catch {
            guard deviceInfo?.udid == udid else { return }
            let message = error as? FileTreeError == nil
                ? RussianCopy.operationError(error)
                : "Слишком глубокая вложенность папок (больше \(FileTreeLoader.maxDepth) уровней)"
            appFileTrees[bundleID] = .failed(message)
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
    func deleteAppFiles(bundleID: String, nodes: [FileNode], keepCopy: Bool) {
        let root = settings.archiveRoot
        runAppFileOperation(bundleID: bundleID, title: "Удаление", status: "Удаляю файлы") { ops in
            RussianCopy.deleteFilesSummary(try await ops.delete(nodes, keepCopy: keepCopy, archiveRoot: root))
        }
    }

    /// Одна операция за раз на всё приложение (фото и приложения тоже). Файловая система Documents
    /// открывается один раз на операцию и освобождается в её конце.
    private func runAppFileOperation(
        bundleID: String, title: String, status: String,
        _ body: @escaping (AppFileOperations) async throws -> String
    ) {
        guard appOperation == nil, photoOperation == nil else { return }
        guard let journal, let udid = deviceInfo?.udid else {
            appOperationResult = AppOperationResult(
                title: title, message: appOperationsUnavailableReason ?? "iPhone не готов")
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
            await loadAppFiles(bundleID, force: true)
            await loadApps()
            appOperation = nil
            appTask = nil
            appOperationResult = AppOperationResult(title: title, message: message)
        }
    }
}
