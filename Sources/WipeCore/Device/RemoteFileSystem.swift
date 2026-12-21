import Foundation

public struct RemoteEntry: Sendable, Hashable {
    public let path: String
    public let isDirectory: Bool
    public let size: Int64

    public init(path: String, isDirectory: Bool, size: Int64) {
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
    }
}

public protocol ReadOnlyRemoteFileSystem: Sendable {
    /// Содержимое папки без "." и "..".
    func list(_ path: String) async throws -> [RemoteEntry]
    func info(_ path: String) async throws -> RemoteEntry
    /// Потоково, чанками по 1 МБ.
    func download(_ path: String, to local: URL) async throws
    /// Потоковое чтение, hex lowercase.
    func sha256(_ path: String) async throws -> String
}

public protocol RemoteFileSystem: ReadOnlyRemoteFileSystem {
    /// Удаляет только файл, нерекурсивно: путь-папка — ошибка, ничего не удаляется.
    func remove(_ path: String) async throws
}
