import Foundation
import WipeCore

/// Папка на диске, как она есть сейчас: где находится, доступна ли, сколько места.
struct FolderStatus: Equatable, Sendable {
    let url: URL
    let available: Bool
    var freeBytes: Int64?
    /// Почему недоступна; nil — доступна. Выясняется вместе со всем остальным: экран к диску не обращается.
    let problem: String?
    /// Запись настроек, из которой взята папка проверки.
    var ref: FolderRef?

    /// Обращается к диску: вызывать не с главного актора.
    static func read(_ url: URL) -> FolderStatus {
        let available = DiskIndex.isReadableFolder(url)
        let free = available ? try? archiveFreeSpace(at: url) : nil
        return FolderStatus(
            url: url, available: available, freeBytes: free == .max ? nil : free,
            problem: available ? nil : problem(url))
    }

    /// «SSD ▸ iPhone»: имя диска и папки, без длинного пути.
    var title: String {
        let parts = url.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return url.lastPathComponent }
        let volume = parts[2]
        if parts.count == 3 { return volume }
        return parts.count == 4 ? "\(volume) ▸ \(parts[3])" : "\(volume) ▸ … ▸ \(url.lastPathComponent)"
    }

    private static func problem(_ url: URL) -> String {
        let parts = url.pathComponents
        if parts.count > 2, parts[1] == "Volumes",
           !FileManager.default.fileExists(atPath: "/Volumes/\(parts[2])") { return "Диск «\(parts[2])» не подключён" }
        return "Папка «\(url.lastPathComponent)» не найдена"
    }
}

/// Папки настроек, найденные на дисках, и исправленные настройки (папку переименовали, диск сменил имя).
struct ResolvedFolders: Sendable {
    var destination: FolderStatus?
    var checks: [FolderStatus] = []
    var destinationBookmark: Data?

    static func read(destination: URL?, bookmark: Data?, checks: [FolderRef]) -> ResolvedFolders {
        var result = ResolvedFolders()
        if let destination {
            let url = FolderRef(path: destination.path, bookmark: bookmark).resolve()
            let status = FolderStatus.read(url)
            result.destination = status
            result.destinationBookmark = status.available ? (try? url.bookmarkData()) ?? bookmark : bookmark
        }
        result.checks = checks.map { ref in
            var status = FolderStatus.read(ref.resolve())
            status.ref = ref
            return status
        }
        return result
    }
}
