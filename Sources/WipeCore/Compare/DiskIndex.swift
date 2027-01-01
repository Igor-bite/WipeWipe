import Foundation
import UniformTypeIdentifiers

public enum CompareError: Error, Equatable, Sendable {
    /// Папки проверки нет или её нельзя прочитать (диск отключён, нет доступа).
    case folderUnavailable(URL)
}

public struct DiskFile: Hashable, Sendable {
    public let url: URL
    public let size: Int64
    public let modified: Date

    public init(url: URL, size: Int64, modified: Date) {
        self.url = url
        self.size = size
        self.modified = modified
    }
}

/// Файлы папок проверки, с которыми есть смысл сверять фото iPhone. Папки только читаются.
public struct DiskIndex: Sendable {
    public private(set) var bySize: [Int64: [DiskFile]] = [:]
    /// Все изображения (только для поиска внешне похожих).
    public private(set) var images: [DiskFile] = []
    /// Сколько вложенных папок и файлов не удалось прочитать.
    public private(set) var unreadable = 0

    private static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
    ]
    /// Оригиналы медиатеки «Фото»; остальное внутри неё — превью и служебные файлы.
    private static let libraryOriginals = ["originals", "Masters"]

    public static func isReadableFolder(_ url: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
    }

    /// Блокирующий обход: вызывать не с главного актора. Отмена задачи прерывает его.
    /// `onProgress` — сколько файлов просмотрено.
    public static func build(
        folders: [URL], sizes: Set<Int64>, includeImages: Bool,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }, onProgress: ((Int) -> Void)? = nil
    ) throws -> DiskIndex {
        var index = DiskIndex()
        var roots: [URL] = []
        var rootPaths = Set<String>()
        for folder in folders {
            guard isReadableFolder(folder) else { throw CompareError.folderUnavailable(folder) }
            let root = folder.resolvingSymlinksInPath()
            if rootPaths.insert(root.path).inserted { roots.append(root) }
        }
        var imageByExtension: [String: Bool] = [:]
        func isImage(_ url: URL) -> Bool {
            let ext = url.pathExtension.lowercased()
            if let known = imageByExtension[ext] { return known }
            let result = UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
            imageByExtension[ext] = result
            return result
        }
        var seen = 0
        /// Выбранные папки и найденные внутри них медиатеки «Фото».
        var pending = roots
        while let start = pending.popLast() {
            if isPhotosLibrary(start) {
                // Оригиналы медиатеки могли выбрать и отдельной папкой — тогда она обходится сама.
                let (readable, locked) = originals(of: start)
                index.unreadable += locked
                pending += readable.filter { !rootPaths.contains($0.resolvingSymlinksInPath().path) }
                continue
            }
            var failed = 0
            guard let walker = FileManager.default.enumerator(
                at: start, includingPropertiesForKeys: resourceKeys, options: [.skipsHiddenFiles],
                errorHandler: { _, _ in failed += 1; return true })
            else { index.unreadable += 1; continue }
            for case let url as URL in walker {
                try checkCancellation()
                guard let v = try? url.resourceValues(forKeys: Set(resourceKeys)) else { failed += 1; continue }
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true {
                    // Вложенная выбранная папка обходится отдельно — здесь её пропускаем.
                    if rootPaths.count > 1, rootPaths.contains(url.resolvingSymlinksInPath().path) {
                        walker.skipDescendants()
                    } else if isPhotosLibrary(url) {
                        walker.skipDescendants()
                        pending.append(url)
                    }
                    continue
                }
                guard v.isRegularFile == true, let size = v.fileSize, size > 0 else { continue }
                seen += 1
                if seen % 500 == 0 { onProgress?(seen) }
                let wanted = sizes.contains(Int64(size)), image = includeImages && isImage(url)
                guard wanted || image else { continue }
                let file = DiskFile(url: url, size: Int64(size), modified: v.contentModificationDate ?? .distantPast)
                if wanted { index.bySize[file.size, default: []].append(file) }
                if image { index.images.append(file) }
            }
            index.unreadable += failed
        }
        onProgress?(seen)
        // Диск могли отключить посреди обхода: тогда найденное неполно.
        for folder in folders where !isReadableFolder(folder) { throw CompareError.folderUnavailable(folder) }
        return index
    }

    private static func isPhotosLibrary(_ url: URL) -> Bool { url.pathExtension.lowercased() == "photoslibrary" }

    /// Папки с оригиналами и сколько из них есть, но не читаются (нет доступа).
    private static func originals(of library: URL) -> (readable: [URL], locked: Int) {
        let existing = libraryOriginals.map { library.appending(path: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let readable = existing.filter(isReadableFolder)
        // В саму медиатеку не пускают — тогда и оригиналов не видно.
        let locked = existing.isEmpty && !isReadableFolder(library) ? 1 : existing.count - readable.count
        return (readable, locked)
    }
}
