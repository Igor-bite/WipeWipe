import Foundation

public struct FileNode: Identifiable, Sendable, Hashable {
    public let path: String
    public var id: String { path }
    public let name: String
    public let isDirectory: Bool
    /// Для папки — сумма потомков.
    public let size: Int64
    /// nil для файлов; отсортированы по size убыв., затем по имени.
    public let children: [FileNode]?

    public init(path: String, name: String, isDirectory: Bool, size: Int64, children: [FileNode]?) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.children = children
    }
}

public enum FileTreeError: Error, Equatable, Sendable {
    /// Вложенность глубже `FileTreeLoader.maxDepth`.
    case tooDeep(path: String)
}

public enum FileTree {
    private final class Builder {
        var children: [String: Builder] = [:]
        var isDirectory: Bool
        var size: Int64 = 0
        init(isDirectory: Bool) { self.isDirectory = isDirectory }
    }

    /// Папки без явной записи создаются из путей файлов; записи вне `root` игнорируются.
    public static func build(_ entries: [RemoteEntry], root: String = "/Documents") -> [FileNode] {
        let top = Builder(isDirectory: true)
        let prefix = root.hasSuffix("/") ? root : root + "/"
        for entry in entries where entry.path.hasPrefix(prefix) {
            let parts = entry.path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: true)
            guard !parts.isEmpty else { continue }
            var node = top
            for (i, part) in parts.enumerated() {
                let last = i == parts.count - 1
                let child = node.children[String(part)] ?? Builder(isDirectory: !last || entry.isDirectory)
                node.children[String(part)] = child
                if last {
                    child.isDirectory = entry.isDirectory || child.isDirectory
                    if !entry.isDirectory { child.size = entry.size }
                }
                node = child
            }
        }
        return nodes(of: top, parent: root.hasSuffix("/") ? String(root.dropLast()) : root)
    }

    private static func nodes(of builder: Builder, parent: String) -> [FileNode] {
        builder.children.map { name, child -> FileNode in
            let path = parent + "/" + name
            guard child.isDirectory else {
                return FileNode(path: path, name: name, isDirectory: false, size: child.size, children: nil)
            }
            let kids = sorted(nodes(of: child, parent: path))
            return FileNode(path: path, name: name, isDirectory: true, size: kids.reduce(0) { $0 + $1.size }, children: kids)
        }
        .sortedBySizeThenName()
    }

    private static func sorted(_ nodes: [FileNode]) -> [FileNode] { nodes.sortedBySizeThenName() }

    /// Выбранные узлы → файлы (папки разворачиваются), без повторов, в порядке выбора и обхода.
    public static func files(under nodes: [FileNode]) -> [FileNode] {
        var seen = Set<String>()
        var result: [FileNode] = []
        func walk(_ node: FileNode) {
            if node.isDirectory {
                node.children?.forEach(walk)
            } else if seen.insert(node.path).inserted {
                result.append(node)
            }
        }
        nodes.forEach(walk)
        return result
    }
}

private extension Array where Element == FileNode {
    func sortedBySizeThenName() -> [FileNode] {
        sorted { $0.size != $1.size ? $0.size > $1.size : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Рекурсивное чтение Documents приложения; вне главного актора.
public enum FileTreeLoader {
    public static let maxDepth = 32

    @concurrent
    public static func load(_ fs: any ReadOnlyRemoteFileSystem, root: String = "/Documents") async throws -> [RemoteEntry] {
        var result: [RemoteEntry] = []
        func walk(_ path: String, depth: Int) async throws {
            try Task.checkCancellation()
            for entry in try await fs.list(path) {
                result.append(entry)
                if entry.isDirectory {
                    guard depth < maxDepth else { throw FileTreeError.tooDeep(path: entry.path) }
                    try await walk(entry.path, depth: depth + 1)
                }
            }
        }
        try await walk(root, depth: 1)
        return result
    }
}

/// Состояние дерева Documents одного приложения в интерфейсе.
public enum AppFileTreeState: Equatable, Sendable {
    case loading
    case loaded([FileNode])
    case failed(String)

    /// Итог чтения. Отмена — не ошибка: прежнее дерево остаётся, а если его не было — состояние
    /// сбрасывается (nil), чтобы следующее раскрытие прочитало заново.
    public static func after(load result: Result<[FileNode], any Error>, previous: AppFileTreeState?, describe: (any Error) -> String) -> AppFileTreeState? {
        switch result {
        case .success(let nodes): return .loaded(nodes)
        case .failure(let error):
            if error is CancellationError {
                if case .loaded? = previous { return previous }
                return nil
            }
            return .failed(describe(error))
        }
    }
}
