import Foundation

/// Настройки приложения в UserDefaults: "archiveRoot" (путь) и "largeVideoBytes" (Int64).
public struct AppSettings: Equatable, Sendable {
    public static let defaultLargeVideoBytes: Int64 = 200_000_000
    public static let archiveRootKey = "archiveRoot"
    public static let largeVideoBytesKey = "largeVideoBytes"

    public var archiveRoot: URL?
    public var largeVideoBytes: Int64

    public init(archiveRoot: URL? = nil, largeVideoBytes: Int64 = AppSettings.defaultLargeVideoBytes) {
        self.archiveRoot = archiveRoot
        self.largeVideoBytes = largeVideoBytes
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        let path = defaults.string(forKey: archiveRootKey).flatMap { $0.isEmpty ? nil : $0 }
        let stored = (defaults.object(forKey: largeVideoBytesKey) as? NSNumber)?.int64Value ?? 0
        return AppSettings(
            archiveRoot: path.map { URL(filePath: $0) },
            largeVideoBytes: stored > 0 ? stored : defaultLargeVideoBytes)
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let archiveRoot { defaults.set(archiveRoot.path, forKey: Self.archiveRootKey) }
        else { defaults.removeObject(forKey: Self.archiveRootKey) }
        defaults.set(NSNumber(value: largeVideoBytes), forKey: Self.largeVideoBytesKey)
    }
}
