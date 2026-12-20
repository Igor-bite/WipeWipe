import Foundation

public enum AppPaths {
    /// `<base или ~/Library/Application Support>/WipeWipe`, каталог создаётся.
    public static func applicationSupport(base: URL? = nil) throws -> URL {
        let root = try base ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try makeDirectory(root.appending(path: "WipeWipe"))
    }

    /// `<base или ~/Library/Caches>/WipeWipe/analysis`, каталог создаётся.
    public static func analysisCache(base: URL? = nil) throws -> URL {
        let root = try base ?? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try makeDirectory(root.appending(path: "WipeWipe").appending(path: "analysis"))
    }

    private static func makeDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
