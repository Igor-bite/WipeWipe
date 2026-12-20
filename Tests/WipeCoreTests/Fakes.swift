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

/// Фейковый телефон для `SafeDeletePipeline`: id → содержимое.
final class FakePhone: @unchecked Sendable {
    private let lock = NSLock()
    private var contents: [String: Data]
    private let remoteOverride: [String: Data]
    private let downloadFails: Set<String>
    private let deleteReturnsThenThrows: Set<String>
    private let cancelAfterDownload: Set<String>
    private let cancelDuringDelete: Set<String>
    private let remoteMissing: Set<String>
    private var throwOnNextDelete = false
    private var _onDelete: (@Sendable ([DeletableItem]) -> Void)?
    private var _downloads = 0
    private var _deleteCalls: [[String]] = []

    init(
        contents: [String: Data], remoteOverride: [String: Data], downloadFails: Set<String>,
        deleteReturnsThenThrows: Set<String>, cancelAfterDownload: Set<String>, cancelDuringDelete: Set<String>,
        remoteMissing: Set<String> = []
    ) {
        self.remoteMissing = remoteMissing
        self.contents = contents
        self.remoteOverride = remoteOverride
        self.downloadFails = downloadFails
        self.deleteReturnsThenThrows = deleteReturnsThenThrows
        self.cancelAfterDownload = cancelAfterDownload
        self.cancelDuringDelete = cancelDuringDelete
    }

    /// Что ещё лежит на телефоне (отсортировано).
    var remaining: [String] { lock.withLock { contents.keys.sorted() } }
    var downloads: Int { lock.withLock { _downloads } }
    /// Идентификаторы каждого вызова `delete` в порядке вызовов.
    var deleteCalls: [[String]] { lock.withLock { _deleteCalls } }
    /// Вызывается в начале каждого `delete` (до удаления) — чтобы проверить состояние архива в этот момент.
    var onDelete: (@Sendable ([DeletableItem]) -> Void)? {
        get { lock.withLock { _onDelete } }
        set { lock.withLock { _onDelete = newValue } }
    }

    func download(_ item: DeletableItem, to url: URL) async throws {
        let data: Data? = lock.withLock {
            _downloads += 1
            return downloadFails.contains(item.identifier) ? nil : contents[item.identifier]
        }
        guard let data else { throw DeviceError.disconnected }
        try data.write(to: url)
        if cancelAfterDownload.contains(item.identifier) { withUnsafeCurrentTask { $0?.cancel() } }
    }

    func remoteSHA256(_ item: DeletableItem) async throws -> String {
        if remoteMissing.contains(item.identifier) { throw DeviceError.service("not found in DCIM") }
        let data: Data? = lock.withLock { remoteOverride[item.identifier] ?? contents[item.identifier] }
        guard let data else { throw DeviceError.service("not found") }
        let s = Hashing.Streaming()
        s.update(data)
        return s.finalize()
    }

    func delete(_ items: [DeletableItem]) async throws -> Set<String> {
        let ids = items.map(\.identifier)
        onDelete?(items)
        if ids.contains(where: cancelDuringDelete.contains) {
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }
        return try lock.withLock {
            _deleteCalls.append(ids)
            if throwOnNextDelete { throw DeviceError.disconnected }
            var deleted = Set<String>()
            for id in ids where contents.removeValue(forKey: id) != nil { deleted.insert(id) }
            if ids.contains(where: deleteReturnsThenThrows.contains) { throwOnNextDelete = true }
            return deleted
        }
    }
}

/// Окружение тестов `SafeDeletePipeline`: фейковый телефон, журнал в памяти, временный архив.
struct PipelineEnv {
    static let created = Date(timeIntervalSince1970: 1_700_000_000)

    let root: URL
    let journal: JournalStore
    let phone: FakePhone
    let items: [DeletableItem]
    let pipeline: SafeDeletePipeline

    /// `items`: id → содержимое; `bytes` элемента = длина содержимого (если не задан `bytesOverride`).
    init(
        items contents: [String: String],
        groups: [String: String] = [:],
        remoteOverride: [String: String] = [:],
        downloadFails: Set<String> = [],
        deleteReturnsThenThrows: Set<String> = [],
        cancelAfterDownload: Set<String> = [],
        cancelDuringDelete: Set<String> = [],
        remoteMissing: Set<String> = [],
        bytesOverride: [String: Int64] = [:],
        freeSpace: Int64 = .max,
        deletionOutcome: Outcome = .freed
    ) {
        let root = tmpDir()
        self.root = root
        journal = try! JournalStore.inMemory()
        let phone = FakePhone(
            contents: contents.mapValues { Data($0.utf8) },
            remoteOverride: remoteOverride.mapValues { Data($0.utf8) },
            downloadFails: downloadFails, deleteReturnsThenThrows: deleteReturnsThenThrows,
            cancelAfterDownload: cancelAfterDownload, cancelDuringDelete: cancelDuringDelete,
            remoteMissing: remoteMissing)
        self.phone = phone
        items = contents.keys.sorted().map { id in
            let name = "\(id).HEIC"
            return DeletableItem(
                kind: .photo, identifier: id, name: name,
                bytes: bytesOverride[id] ?? Int64(contents[id]!.utf8.count), groupID: groups[id],
                archiveURL: ArchiveLayout.photoURL(root: root, name: name, created: Self.created))
        }
        let ops = DeleteOperations(
            download: { try await phone.download($0, to: $1) },
            remoteSHA256: { try await phone.remoteSHA256($0) },
            delete: { try await phone.delete($0) },
            freeSpace: { _ in freeSpace })
        pipeline = SafeDeletePipeline(journal: journal, ops: ops, deletionOutcome: deletionOutcome)
    }

    /// Обычные (не скрытые) файлы в архиве; служебный `.wipewipe-tmp` не считается.
    func filesInArchive() -> [URL] {
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else { return [] }
        return e.compactMap { $0 as? URL }.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    /// Содержимое служебного временного каталога (пусто, если его нет).
    func tempLeftovers() -> [String] {
        let tmp = root.appending(path: ".wipewipe-tmp")
        return (try? FileManager.default.subpathsOfDirectory(atPath: tmp.path)) ?? []
    }

    func outcomes() throws -> [String: Outcome] {
        Dictionary(uniqueKeysWithValues: try journal.all().map { ($0.identifier, $0.outcome) })
    }
}
