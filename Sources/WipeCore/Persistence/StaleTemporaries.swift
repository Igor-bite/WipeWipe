import Foundation

/// Остатки после аварии, которые безопасно удалить при запуске (операций ещё нет): содержимое
/// `<архив>/.wipewipe-tmp` (недокачанные копии, могут быть гигабайтными) и временной папки анализа.
/// Тайник спутников `.wipewipe-attachments` не трогается никогда — там может лежать единственная копия
/// правок уже удалённых фото. По символическим ссылкам не ходит: папка-ссылка пропускается, ссылка внутри
/// удаляется сама, без цели.
public enum StaleTemporaries {
    public static func remove(archiveRoot: URL?, analysisCache: URL?) {
        if let archiveRoot {
            let tmp = archiveRoot.appending(path: SafeDeletePipeline.tempDirectoryName, directoryHint: .isDirectory)
            if clearContents(of: tmp) {
                _ = tmp.withUnsafeFileSystemRepresentation { $0.map { rmdir($0) } }
            }
        }
        if let analysisCache { _ = clearContents(of: analysisCache) }
    }

    /// Удаляет всё внутри `directory`, если это настоящая папка (не ссылка). true — папка была очищена.
    private static func clearContents(of directory: URL) -> Bool {
        let fm = FileManager.default
        // attributesOfItem не проходит по последней ссылке пути (lstat).
        guard let type = (try? fm.attributesOfItem(atPath: directory.path))?[.type] as? FileAttributeType,
              type == .typeDirectory,
              let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return false }
        for child in children { try? fm.removeItem(at: child) }
        return true
    }
}
