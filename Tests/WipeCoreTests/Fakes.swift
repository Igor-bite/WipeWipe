import CoreGraphics
import Foundation
import Synchronization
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

    // MARK: Приложения
    var apps: [AppInfo] = []
    var listAppsError: DeviceError?
    /// Ошибки uninstallApp по bundleID.
    var uninstallErrors: [String: any Error] = [:]
    /// Вызывается в начале каждого uninstallApp (до ошибки/успеха).
    var onUninstall: (@Sendable (String) -> Void)?
    var icons: [String: Data] = [:]
    private var _uninstallCalls: [String] = []
    var uninstallCalls: [String] { callLock.withLock { _uninstallCalls } }

    func listApps(udid: String) async throws -> [AppInfo] {
        if let listAppsError { throw listAppsError }
        return apps
    }
    func uninstallApp(udid: String, bundleID: String) async throws {
        callLock.withLock { _uninstallCalls.append(bundleID) }
        onUninstall?(bundleID)
        if let e = uninstallErrors[bundleID] { throw e }
        callLock.withLock { apps.removeAll { $0.bundleID == bundleID } }
    }
    func appIcon(udid: String, bundleID: String) async throws -> Data? { icons[bundleID] }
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

    /// Как AFC: только файл, нерекурсивно; папка или отсутствующий путь — ошибка, ничего не удалено.
    func remove(_ path: String) async throws {
        try lock.withLock {
            guard files[path] != nil else { throw DeviceError.service("не файл: \(path)") }
            files[path] = nil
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

/// Фейковый `PhotoSource`: файлы в памяти, спутники AAE/XMP, удаление расширяется до групп (как у настоящего).
final class FakePhotoSource: PhotoSource, @unchecked Sendable {
    let deletionMode: DeletionMode
    private let lock = NSLock()
    private var items: [PhotoItem]
    private var contents: [PhotoKey: Data]
    /// Ключ → имя спутника → содержимое.
    private var attachments: [PhotoKey: [String: Data]]
    private var _deleteCalls: [[String]] = []
    private var _deleteError: (any Error)?

    init(
        items: [(PhotoItem, String)], attachments: [PhotoKey: [String: String]] = [:],
        deletionMode: DeletionMode = .recentlyDeleted
    ) {
        self.items = items.map(\.0)
        self.contents = Dictionary(uniqueKeysWithValues: items.map { ($0.0.key, Data($0.1.utf8)) })
        self.attachments = attachments.mapValues { $0.mapValues { Data($0.utf8) } }
        self.deletionMode = deletionMode
    }

    /// Имена файлов, ещё лежащих на «телефоне» (отсортировано).
    var remaining: [String] { lock.withLock { items.map(\.key.name).sorted() } }
    /// Имена из каждого вызова `delete`.
    var deleteCalls: [[String]] { lock.withLock { _deleteCalls } }
    /// Если задано — `delete` бросает эту ошибку, ничего не удаляя.
    var deleteError: (any Error)? {
        get { lock.withLock { _deleteError } }
        set { lock.withLock { _deleteError = newValue } }
    }

    func catalog() async throws -> [PhotoItem] { lock.withLock { items } }

    func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        throw DeviceError.service("нет превью")
    }

    func thumbnail(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        throw DeviceError.service("нет превью")
    }

    private var _reads = 0
    private var _readError: (any Error)?
    private var _readOverride: [String: Data] = [:]
    /// Сколько раз читали куски.
    var reads: Int { lock.withLock { _reads } }
    /// Если задано — `read` бросает эту ошибку.
    var readError: (any Error)? {
        get { lock.withLock { _readError } }
        set { lock.withLock { _readError = newValue } }
    }
    /// Имя → содержимое, которое `read` отдаёт вместо настоящего.
    var readOverride: [String: Data] {
        get { lock.withLock { _readOverride } }
        set { lock.withLock { _readOverride = newValue } }
    }

    func read(_ item: PhotoItem, offset: Int64, length: Int) async throws -> Data {
        try lock.withLock {
            _reads += 1
            if let _readError { throw _readError }
            guard let data = _readOverride[item.key.name] ?? contents[item.key], Int(offset) + length <= data.count
            else { throw DeviceError.service("нет на телефоне: \(item.key.name)") }
            return data.subdata(in: Int(offset)..<Int(offset) + length)
        }
    }

    func download(_ item: PhotoItem, to directory: URL) async throws -> URL {
        let (data, extra): (Data?, [String: Data]) = lock.withLock { (contents[item.key], attachments[item.key] ?? [:]) }
        guard let data else { throw DeviceError.service("нет на телефоне: \(item.key.name)") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let main = ArchiveLayout.uniqued(directory.appending(path: item.key.name))
        try data.write(to: main, options: .withoutOverwriting)
        for (name, d) in extra {
            try d.write(to: ArchiveLayout.uniqued(directory.appending(path: name)), options: .withoutOverwriting)
        }
        return main
    }

    func delete(_ selected: [PhotoItem]) async throws -> Set<PhotoKey> {
        try lock.withLock {
            _deleteCalls.append(selected.map(\.key.name))
            if let _deleteError { throw _deleteError }
            // Как ImageCapturePhotoSource: ровно переданное, без расширения до групп.
            let targets = Set(selected.map(\.key))
            let deleted = Set(items.map(\.key)).intersection(targets)
            items.removeAll { deleted.contains($0.key) }
            for k in deleted { contents[k] = nil; attachments[k] = nil }
            return deleted
        }
    }
}

/// Поставщик изображений и анализатор для `AnalysisPipeline`: считает вызовы и одновременные запросы,
/// умеет падать на выбранных именах и «зависать» (до отмены) после первых `fastCalls` вызовов.
final class FakeAnalyzer: Sendable {
    struct State {
        var imageCalls: [String] = []
        var inFlight = 0
        var peak = 0
    }

    let state = Mutex(State())
    /// Имена, на которых `imageFor` бросает ошибку.
    let failImage: Set<String>
    /// Имена, на которых `analyze` бросает ошибку (изображение помечается шириной 2).
    let failAnalyze: Set<String>
    /// Сколько первых вызовов `imageFor` отвечают сразу; остальные спят до отмены. nil — все с задержкой `delay`.
    let fastCalls: Int?
    let delay: Duration

    struct Failure: Error {}

    init(failImage: Set<String> = [], failAnalyze: Set<String> = [], fastCalls: Int? = nil, delay: Duration = .milliseconds(5)) {
        self.failImage = failImage
        self.failAnalyze = failAnalyze
        self.fastCalls = fastCalls
        self.delay = delay
    }

    var imageCalls: [String] { state.withLock { $0.imageCalls } }
    var peak: Int { state.withLock { $0.peak } }

    @Sendable func image(for item: PhotoItem) async throws -> CGImage {
        let n = state.withLock {
            $0.imageCalls.append(item.key.name)
            $0.inFlight += 1
            $0.peak = max($0.peak, $0.inFlight)
            return $0.imageCalls.count
        }
        defer { state.withLock { $0.inFlight -= 1 } }
        if let fastCalls {
            if n > fastCalls { try await Task.sleep(for: .seconds(60)) }
        } else {
            try await Task.sleep(for: delay)
        }
        if failImage.contains(item.key.name) { throw Failure() }
        // Ширина 2 — сигнал анализатору упасть; dHash кодируется высотой (одинаковая высота — «дубли»).
        return TestImages.solid(width: failAnalyze.contains(item.key.name) ? 2 : 1, height: 1)
    }

    @Sendable func analyze(_ image: CGImage) async throws -> PhotoAnalysis {
        if image.width == 2 { throw Failure() }
        return .fixture(dHash: UInt64(image.height))
    }
}
