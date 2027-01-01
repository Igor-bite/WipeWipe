import Foundation

/// Настройки приложения в UserDefaults.
public struct AppSettings: Equatable, Sendable {
    public static let defaultLargeVideoBytes: Int64 = 200_000_000
    public static let defaultThumbnailSize = 140.0
    public static let thumbnailSizes = 90.0...280.0
    public static let archiveRootKey = "archiveRoot"
    public static let archiveBookmarkKey = "archiveBookmark"
    public static let largeVideoBytesKey = "largeVideoBytes"
    public static let skipDestinationCheckKey = "skipDestinationCheck"
    public static let checkFoldersKey = "checkFolders"
    public static let visualCheckKey = "visualCheck"
    public static let thumbnailSizeKey = "thumbnailSize"

    /// Куда скачивать; сюда же идут копии при удалении «с копией».
    public var archiveRoot: URL? {
        didSet { if archiveRoot?.path != oldValue?.path { archiveBookmark = nil } }
    }
    /// Bookmark `archiveRoot`; сбрасывается вместе с папкой.
    public var archiveBookmark: Data?
    public var largeVideoBytes: Int64
    /// Искать дубликаты и в папке назначения.
    public var checkDestination = true
    /// Где ещё искать дубликаты.
    public var checkFolders: [FolderRef] = []
    /// Искать и внешне похожие.
    public var visualCheck = false
    /// Сторона превью в сетке, pt.
    public var thumbnailSize = AppSettings.defaultThumbnailSize

    public init(archiveRoot: URL? = nil, largeVideoBytes: Int64 = AppSettings.defaultLargeVideoBytes) {
        self.archiveRoot = archiveRoot
        self.largeVideoBytes = largeVideoBytes
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        let path = defaults.string(forKey: archiveRootKey).flatMap { $0.isEmpty ? nil : $0 }
        let stored = (defaults.object(forKey: largeVideoBytesKey) as? NSNumber)?.int64Value ?? 0
        var s = AppSettings(
            archiveRoot: path.map { URL(filePath: $0) },
            largeVideoBytes: stored > 0 ? stored : defaultLargeVideoBytes)
        s.archiveBookmark = path == nil ? nil : defaults.data(forKey: archiveBookmarkKey)
        s.checkDestination = !defaults.bool(forKey: skipDestinationCheckKey)
        s.checkFolders = defaults.data(forKey: checkFoldersKey)
            .flatMap { try? JSONDecoder().decode([FolderRef].self, from: $0) } ?? []
        s.visualCheck = defaults.bool(forKey: visualCheckKey)
        if let size = (defaults.object(forKey: thumbnailSizeKey) as? NSNumber)?.doubleValue,
           thumbnailSizes.contains(size) { s.thumbnailSize = size }
        return s
    }

    public func save(to defaults: UserDefaults = .standard) {
        func put(_ value: Any?, _ key: String) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        put(archiveRoot?.path, Self.archiveRootKey)
        put(archiveBookmark, Self.archiveBookmarkKey)
        put(NSNumber(value: largeVideoBytes), Self.largeVideoBytesKey)
        put(!checkDestination, Self.skipDestinationCheckKey)
        put(checkFolders.isEmpty ? nil : try? JSONEncoder().encode(checkFolders), Self.checkFoldersKey)
        put(visualCheck, Self.visualCheckKey)
        put(thumbnailSize, Self.thumbnailSizeKey)
    }
}
