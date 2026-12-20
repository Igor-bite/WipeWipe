import Foundation
import WipeCore

final class FakeBridge: DeviceBridging, @unchecked Sendable {
    var udids: [String] = []
    var infoResult: Result<DeviceInfo, DeviceError> = .failure(.notFound)
    var pairingResult: Result<Void, DeviceError> = .success(())
    var storageResult: Result<StorageInfo, DeviceError> = .failure(.notFound)
    /// Удобство для тестов состояния: ошибка info(); nil — вернуть infoResult.
    var infoError: DeviceError?
    /// Ответы info() по UDID (для нескольких устройств); иначе infoResult.
    var infos: [String: DeviceInfo] = [:]
    /// Ошибки info() по UDID (приоритетнее infos/infoResult).
    var infoErrors: [String: DeviceError] = [:]
    private let callLock = NSLock()
    private var _pairingCalls: [String] = []
    private var _listCalls = 0
    var pairingCalls: [String] { callLock.withLock { _pairingCalls } }
    var listCalls: Int { callLock.withLock { _listCalls } }

    init() {}
    init(udids: [String], info: DeviceInfo) {
        self.udids = udids
        self.infoResult = .success(info)
    }

    func listUDIDs() async throws -> [String] {
        callLock.withLock { _listCalls += 1 }
        return udids
    }
    func info(udid: String) async throws -> DeviceInfo {
        if let e = infoErrors[udid] { throw e }
        if let infoError { throw infoError }
        if let i = infos[udid] { return i }
        return try infoResult.get()
    }
    func requestPairing(udid: String) async throws {
        callLock.withLock { _pairingCalls.append(udid) }
        try pairingResult.get()
    }
    func storage(udid: String) async throws -> StorageInfo { try storageResult.get() }

    var media = FakeRemoteFS()
    var documents: [String: FakeRemoteFS] = [:]
    func mediaReadOnly(udid: String) async throws -> any ReadOnlyRemoteFileSystem { media }
    func appDocuments(udid: String, bundleID: String) async throws -> any RemoteFileSystem {
        guard let fs = documents[bundleID] else { throw DeviceError.service("no such app") }
        return fs
    }
}

/// In-memory путь→данные. Каталоги выводятся из префиксов путей. Task 6 переиспользует.
final class FakeRemoteFS: RemoteFileSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data]
    private var removedPaths: [String] = []

    init(files: [String: Data] = [:]) { self.files = files }

    var paths: [String] { lock.withLock { files.keys.sorted() } }
    var removed: [String] { lock.withLock { removedPaths } }

    private func data(_ path: String) throws -> Data {
        try lock.withLock {
            guard let d = files[path] else { throw DeviceError.service("not found") }
            return d
        }
    }

    func list(_ path: String) async throws -> [RemoteEntry] {
        let base = path.hasSuffix("/") ? path : path + "/"
        return try lock.withLock {
            var seen = Set<String>()
            var result: [RemoteEntry] = []
            for (p, data) in files where p.hasPrefix(base) {
                let rest = p.dropFirst(base.count)
                let name = String(rest.split(separator: "/").first ?? "")
                guard !name.isEmpty, seen.insert(name).inserted else { continue }
                let isDir = rest.contains("/")
                result.append(RemoteEntry(path: base + name, isDirectory: isDir, size: isDir ? 0 : Int64(data.count)))
            }
            if result.isEmpty && files[path] == nil { throw DeviceError.service("not found") }
            return result.sorted { $0.path < $1.path }
        }
    }

    func info(_ path: String) async throws -> RemoteEntry {
        try lock.withLock {
            if let d = files[path] { return RemoteEntry(path: path, isDirectory: false, size: Int64(d.count)) }
            if files.keys.contains(where: { $0.hasPrefix(path + "/") }) {
                return RemoteEntry(path: path, isDirectory: true, size: 0)
            }
            throw DeviceError.service("not found")
        }
    }

    func download(_ path: String, to local: URL) async throws {
        try data(path).write(to: local)
    }

    func sha256(_ path: String) async throws -> String {
        let s = Hashing.Streaming()
        s.update(try data(path))
        return s.finalize()
    }

    func remove(_ path: String) async throws {
        lock.withLock {
            files = files.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
            removedPaths.append(path)
        }
    }
}
