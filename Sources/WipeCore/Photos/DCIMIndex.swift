import Foundation

/// Имя файла → пути в `/DCIM` (AFC, только чтение). Строится один раз на загрузку каталога;
/// нужен для сверки копии повторным чтением оригинала.
public struct DCIMIndex: Sendable {
    private let byName: [String: [RemoteEntry]]

    public init(entries: [RemoteEntry]) {
        var byName: [String: [RemoteEntry]] = [:]
        for e in entries where !e.isDirectory {
            let name = e.path.split(separator: "/").last.map(String.init) ?? e.path
            byName[name, default: []].append(e)
        }
        self.byName = byName
    }

    /// Рекурсивный обход `root` через `fs`.
    public static func build(from fs: any ReadOnlyRemoteFileSystem, root: String = "/DCIM") async throws -> DCIMIndex {
        var files: [RemoteEntry] = []
        var pending = [root]
        while let dir = pending.popLast() {
            for entry in try await fs.list(dir) {
                if entry.isDirectory { pending.append(entry.path) } else { files.append(entry) }
            }
        }
        return DCIMIndex(entries: files)
    }

    /// Единственный файл с таким именем — его путь; несколько — тот, чей размер равен `size`
    /// (если такой ровно один); иначе nil.
    public func path(name: String, size: Int64) -> String? {
        guard let candidates = byName[name] else { return nil }
        if candidates.count == 1 { return candidates[0].path }
        let sameSize = candidates.filter { $0.size == size }
        return sameSize.count == 1 ? sameSize[0].path : nil
    }
}
