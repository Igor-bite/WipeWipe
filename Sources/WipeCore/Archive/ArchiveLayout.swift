import Foundation

public enum ArchiveLayout {
    /// `root/Фото/ГГГГ/ММ/name`
    public static func photoURL(root: URL, name: String, created: Date, calendar: Calendar = .current) -> URL {
        let parts = calendar.dateComponents([.year, .month], from: created)
        let year = String(parts.year ?? 0)
        let month = String(format: "%02d", parts.month ?? 0)
        return root.appending(path: "Фото").appending(path: year).appending(path: month).appending(path: name)
    }

    /// `root/Файлы/<bundleID>/<remotePath без "/Documents">`
    public static func appFileURL(root: URL, bundleID: String, remotePath: String) -> URL {
        var relative = remotePath
        if relative == "/Documents" {
            relative = ""
        } else if relative.hasPrefix("/Documents/") {
            relative.removeFirst("/Documents".count)
        }
        var url = root.appending(path: "Файлы").appending(path: bundleID)
        for component in relative.split(separator: "/") {
            url = url.appending(path: String(component))
        }
        return url
    }

    /// Свободное имя: "IMG (2).HEIC", "IMG (3).HEIC"…; без расширения — "name (2)".
    public static func uniqued(_ url: URL, fileManager: FileManager = .default) -> URL {
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let dir = url.deletingLastPathComponent()
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            let candidate = dir.appending(path: name)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
