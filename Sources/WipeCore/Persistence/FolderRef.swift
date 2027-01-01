import Foundation

/// Выбранная человеком папка: путь и bookmark. По bookmark папка находится и после переименования, и когда
/// диск подключился под другим именем (`/Volumes/SSD 1`).
public struct FolderRef: Codable, Hashable, Sendable {
    public var path: String
    public var bookmark: Data?

    /// Обращается к диску (создаёт bookmark).
    public init(_ url: URL) {
        path = url.path
        bookmark = try? url.bookmarkData()
    }

    public init(path: String, bookmark: Data?) {
        self.path = path
        self.bookmark = bookmark
    }

    /// Где папка сейчас. Ничего не монтирует и не показывает окон, но обращается к диску: вызывать не с
    /// главного актора (зависший сетевой диск отвечает долго).
    public func resolve() -> URL {
        var stale = false
        if let bookmark,
           let url = try? URL(
               resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,
               bookmarkDataIsStale: &stale),
           !Self.isInTrash(url), DiskIndex.isReadableFolder(url) {
            return url
        }
        return URL(filePath: path)
    }

    /// Bookmark находит папку и в Корзине, но копии там пропали бы при её очистке.
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
}
