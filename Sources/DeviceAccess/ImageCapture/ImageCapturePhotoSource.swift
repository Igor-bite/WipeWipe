import CoreGraphics
import Foundation
import ImageCaptureCore
import ImageIO
import WipeCore

public enum DeviceFindings {
    /// Консервативно: удалённое через ImageCaptureCore считается попавшим в «Недавно удалённые».
    /// pending device test — see docs/device-findings.md
    public static let photoDeletionMode: DeletionMode = .recentlyDeleted
}

/// Камера, которую видит ImageCaptureCore (для зонда).
public struct ICCCameraSummary: Sendable {
    public let name: String
    public let serial: String?
    public let matchesUDID: Bool
}

/// Сырые поля `ICCameraFile` (для зонда, docs/device-findings.md).
public struct ICCFileDiagnostics: Sendable {
    public let groupUUID: String?
    public let burstUUID: String?
    public let relatedUUID: String?
    /// Имена `sidecarFiles`.
    public let sidecars: [String]
    public let pairedRawImage: String?
    /// Имена спутников, не являющихся фото/видео (AAE/XMP): выгружаются и удаляются вместе с файлом.
    public let attachments: [String]
}

/// Фото iPhone через ImageCaptureCore. Колбэки ImageCaptureCore приходят через главный run loop,
/// поэтому класс живёт на главном акторе; процесс должен крутить главный run loop.
///
/// `download` и `delete` работают ровно с переданными элементами (плюс их спутники AAE/XMP); целые группы
/// (Live Photo) собирает вызывающий — см. `expandedTargets`.
@MainActor
public final class ImageCapturePhotoSource: PhotoSource {
    public nonisolated let deletionMode: DeletionMode
    private let udid: String
    private let media: any ReadOnlyRemoteFileSystem
    /// Ожидание камеры, сессии и превью; для каталога — максимум без прогресса.
    static let timeout: Duration = .seconds(30)
    /// Загрузка/удаление: как часто проверять, растёт ли передача.
    static let stallPoll: Duration = .seconds(5)
    /// Загрузка/удаление: зависло, если столько не растут ни `Progress`, ни файлы в папке загрузки.
    static let stallLimit: Duration = .seconds(60)
    /// Удаление без `Progress` (следить не за чем): максимум ожидания.
    static let stallLimitWithoutSignals: Duration = .seconds(600)

    private let browser = ICDeviceBrowser()
    private let relay = EventRelay()
    private var camera: ICCameraDevice?
    private var catalogComplete = false
    /// Каталог был, но пропал вместе с соединением.
    private var catalogLost = false
    private var readyTask: Task<Void, any Error>?
    private var deviceSignal: Signal<Void>?
    private var sessionSignal: Signal<Void>?
    private var accessSignal: Signal<Void>?
    private var lastAccessRequest: ContinuousClock.Instant?
    static let accessRequestInterval: Duration = .seconds(10)
    private var catalogSignal: Signal<Void>?
    private var lastCatalogProgress: (percent: Int, count: Int)?
    /// Текущие запросы к файлам (превью, загрузка, удаление): при отключении завершаются ошибкой.
    private var pendingOps: [ObjectIdentifier: @MainActor (DeviceError) -> Void] = [:]

    private struct Entry {
        let part: CatalogPart<ICCameraFile>
        let item: PhotoItem
        var file: ICCameraFile { part.file }
        var attachments: [ICCameraFile] { part.attachments }
    }
    private var entries: [PhotoKey: Entry] = [:]
    /// Текущий каталог в исходном порядке (для расширения выбора до групп).
    private var catalogItems: [PhotoItem] = []
    /// Ключи, удалённые этим источником (за всё время его жизни): повторный `delete` их просто возвращает.
    private var deletedKeys: Set<PhotoKey> = []

    public private(set) var browsedCameras: [ICCCameraSummary] = []

    public init(udid: String, media: any ReadOnlyRemoteFileSystem, deletionMode: DeletionMode) {
        self.udid = udid
        self.media = media
        self.deletionMode = deletionMode
        relay.owner = self
        browser.delegate = relay
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(
            rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) ?? .camera
    }

    isolated deinit {
        browser.delegate = nil
        browser.stop()
        camera?.delegate = nil
        if camera?.hasOpenSession == true { camera?.requestCloseSession() }
    }

    /// Запускает поиск камер (идемпотентно); нужен, чтобы `cameraStatus` работал до первого `catalog()`.
    public func startBrowsing() {
        photoLog.notice("startBrowsing isBrowsing=\(self.browser.isBrowsing) known=\(self.browser.devices?.count ?? -1)")
        if !browser.isBrowsing { browser.start() }
        for device in browser.devices ?? [] { deviceAdded(device) }
    }

    /// Если доступ к iPhone ограничен — просит сессию (iOS снимает ограничение только после запроса с Mac
    /// при разблокированном экране). Не чаще `accessRequestInterval`; итог приходит событиями
    /// (`cameraDeviceDidRemoveAccessRestriction`, READY), ошибку запроса (-9943 «Please unlock») игнорируем.
    public func requestAccessIfRestricted() {
        guard let cam = camera else { return }
        let now = ContinuousClock.now
        guard shouldRequestAccess(
            restricted: cam.isAccessRestrictedAppleDevice, hasOpenSession: cam.hasOpenSession,
            lastRequest: lastAccessRequest, now: now, minInterval: Self.accessRequestInterval)
        else { return }
        photoLog.notice("requestAccess: requesting session (restricted=\(cam.isAccessRestrictedAppleDevice) open=\(cam.hasOpenSession))")
        lastAccessRequest = now
        cam.delegate = relay
        // До открытия сессии: иначе каталог придёт JPEG/H.264 вместо оригиналов.
        cam.mediaPresentation = .originalAssets
        catalogComplete = false
        cam.requestOpenSession(options: nil) { @Sendable error in
            photoLog.notice("requestAccess: completion error=\(String(describing: error), privacy: .public)")
        }
    }

    public var cameraStatus: CameraStatus {
        DeviceAccess.cameraStatus(found: camera != nil, restricted: camera?.isAccessRestrictedAppleDevice == true)
    }

    // MARK: PhotoSource

    public func catalog() async throws -> [PhotoItem] {
        try await ensureReady()
        let index = try await DCIMIndex.build(from: media)
        guard let cam = camera else { throw DeviceError.disconnected }
        let files = (cam.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
        return rebuildEntries(files: files, index: index)
    }

    public func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        let entry = try entry(for: item)
        let thumb = try? await thumbnail(of: entry.file, maxPixel: maxPixel)
        let plan = analysisImagePlan(
            thumbnailLongestSide: thumb.map { max($0.width, $0.height) },
            maxPixel: maxPixel, isVideo: isVideoUTI(item.uti))
        switch plan {
        case .useThumbnail:
            guard let thumb else { throw DeviceError.service("нет превью: \(item.key.name)") }
            return thumb
        case .fail:
            throw DeviceError.service("нет превью: \(item.key.name)")
        case .downloadOriginal:
            return try await downsampledOriginal(of: entry.file, maxPixel: maxPixel)
        }
    }

    public func thumbnail(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        try await thumbnail(of: try entry(for: item).file, maxPixel: maxPixel)
    }

    /// Кусок оригинала (`requestReadData`): путь в DCIM не нужен, файл целиком не скачивается.
    public func read(_ item: PhotoItem, offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length > 0, offset + Int64(length) <= item.key.size else {
            throw DeviceError.service("чтение за пределами файла: \(item.key.name)")
        }
        let file = try entry(for: item).file
        let data: Data = try await perform("чтение \(item.key.name)", watch: .fixed) { signal in
            file.requestReadData(atOffset: off_t(offset), length: off_t(length)) { @Sendable data, error in
                let r: Result<Data, any Error> = error.map { .failure(mapICCError($0)) }
                    ?? data.map { .success($0) } ?? .failure(DeviceError.service("пустой ответ при чтении"))
                Task { @MainActor in signal.finish(r) }
            }
            return nil
        }
        guard data.count == length else {
            throw DeviceError.service("прочитано \(data.count) байт из \(length): \(item.key.name)")
        }
        return data
    }

    /// Выгружает только `item` и его спутники AAE/XMP (без пары по группе — группы собирает вызывающий).
    /// Всегда создаёт **новые** файлы в `directory` (при совпадении имени — "IMG_1-1.HEIC"), никогда не
    /// возвращает уже лежавший там файл. Вызывающий передаёт свою отдельную временную папку.
    public func download(_ item: PhotoItem, to directory: URL) async throws -> URL {
        _ = try entry(for: item)
        let files = try downloadTargets(for: item.key) { entries[$0]?.part }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        for file in files { urls.append(try await downloadNewFile(file, to: directory)) }
        return urls[0]
    }

    /// Удаляет ровно `items` (и их спутники AAE/XMP), без расширения до групп по текущему каталогу —
    /// целостность групп обеспечивает вызывающий. Элементы не из текущего каталога пропускаются (ошибка —
    /// только если удалять нечего). Возвращает ключи реально удалённых. Идемпотентно: ключи, уже удалённые
    /// этим источником, возвращаются без обращения к устройству.
    public func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey> {
        let plan = try planDeletion(items, catalog: catalogItems, deletedKeys: deletedKeys)
        let targets = plan.toDelete.compactMap { entries[$0.key] }
        guard !targets.isEmpty else {
            if plan.alreadyDeleted.isEmpty { throw DeviceError.service("фото не из текущего каталога") }
            return plan.alreadyDeleted
        }
        guard let cam = camera else { throw DeviceError.disconnected }
        if cam.isAccessRestrictedAppleDevice { throw DeviceError.locked }
        if cam.isLocked { throw DeviceError.service("камера запрещает удаление (isLocked)") }
        guard cam.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue) else {
            throw DeviceError.service("камера не поддерживает удаление файлов")
        }
        let files = targets.flatMap { [$0.file] + $0.attachments }
        // Не отменяемо: отмена задачи не останавливает удаление на iPhone, поэтому ждём настоящий итог —
        // иначе журнал запишет «отменено», а файлы всё равно пропадут с телефона.
        let deleted: DeletedFiles = try await perform(
            "удаление", watch: .transfer(downloadsTo: nil), cancellable: false
        ) { signal in
            cam.requestDeleteFiles(
                files,
                deleteFailed: { @Sendable _ in },
                completion: { @Sendable result, error in
                    let ok = DeletedFiles(result[.successful] ?? [])
                    let r: Result<DeletedFiles, any Error> =
                        ok.isEmpty ? error.map { .failure(mapICCError($0)) } ?? .success(ok) : .success(ok)
                    Task { @MainActor in signal.finish(r) }
                })
        }
        var keys = Set<PhotoKey>()
        for t in targets where deleted.contains(t.file) {
            keys.insert(t.item.key)
            entries[t.item.key] = nil
        }
        catalogItems.removeAll { keys.contains($0.key) }
        deletedKeys.formUnion(keys)
        return keys.union(plan.alreadyDeleted)
    }

    /// Выбор, расширенный до целых групп текущего каталога (Live Photo) — для вызывающего, который сам
    /// собирает группы перед `delete` (зонд).
    public func expandedTargets(_ items: [PhotoItem]) throws -> [PhotoItem] {
        try expandTargets(items, catalog: catalogItems)
    }

    // MARK: Диагностика для зонда

    public var cameraSerialNumber: String? { camera?.serialNumberString }
    public var cameraCanDelete: Bool {
        camera?.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue) ?? false
    }
    public var usesOriginalAssets: Bool { camera?.mediaPresentation == .originalAssets }

    public func diagnostics(for item: PhotoItem) -> ICCFileDiagnostics? {
        guard let e = entries[item.key] else { return nil }
        return ICCFileDiagnostics(
            groupUUID: e.file.groupUUID, burstUUID: e.file.burstUUID, relatedUUID: e.file.relatedUUID,
            sidecars: (e.file.sidecarFiles ?? []).map { $0.name ?? "?" },
            pairedRawImage: e.file.pairedRawImage?.name,
            attachments: e.attachments.map { $0.name ?? "?" })
    }

    // MARK: Каталог

    private func rebuildEntries(files: [ICCameraFile], index: DCIMIndex) -> [PhotoItem] {
        func input(_ f: ICCameraFile, withSidecars: Bool) -> CatalogInput<ICCameraFile>? {
            guard f.name != nil else { return nil }
            let sidecars = withSidecars
                ? (f.sidecarFiles ?? []).compactMap { ($0 as? ICCameraFile).flatMap { input($0, withSidecars: false) } }
                : []
            return CatalogInput(
                file: f, key: Self.key(of: f), uti: f.uti ?? "public.data", groupUUID: f.groupUUID, sidecars: sidecars)
        }
        let parts = assembleCatalog(files.compactMap { input($0, withSidecars: true) })
        entries = [:]
        catalogLost = false
        catalogItems = parts.map { part in
            let item = PhotoItem(
                key: part.key, dcimPath: index.path(name: part.key.name, size: part.key.size), uti: part.uti,
                pixelWidth: part.file.width, pixelHeight: part.file.height,
                durationSeconds: isVideoUTI(part.uti) ? part.file.duration : nil,
                groupID: part.groupID, kind: part.kind)
            entries[part.key] = Entry(part: part, item: item)
            return item
        }
        // Файл снова в каталоге (например, удаление не дошло) — он больше не считается удалённым.
        deletedKeys.subtract(catalogItems.map(\.key))
        return catalogItems
    }

    private static func key(of file: ICCameraFile) -> PhotoKey {
        PhotoKey(
            name: file.name ?? "",
            size: Int64(file.fileSize),
            created: file.creationDate ?? file.fileCreationDate ?? file.exifCreationDate ?? Date(timeIntervalSince1970: 0))
    }

    private func entry(for item: PhotoItem) throws -> Entry {
        guard let e = entries[item.key] else {
            // Отключение очищает каталог: это не сбой одного файла, продолжать со следующими незачем.
            if catalogLost { throw DeviceError.disconnected }
            throw DeviceError.service("фото не из текущего каталога: \(item.key.name)")
        }
        return e
    }

    // MARK: Запросы к файлам (таймаут + отказ при отключении)

    private enum Watch {
        /// Ошибка после одного `timeout`.
        case fixed
        /// Ошибка после `stallLimit` без роста `Progress.completedUnitCount` и байт в папке `downloadsTo`
        /// (`StallDetector`; без обоих сигналов — `stallLimitWithoutSignals`).
        case transfer(downloadsTo: URL?)
    }

    /// `start` запускает запрос и возвращает его `Progress` (если есть); колбэк запроса завершает `signal`.
    /// Ожидание прерывается отключением камеры (`resetSession`), таймаутом и — если `cancellable` — отменой
    /// задачи (запрос ImageCaptureCore при этом просится остановиться через `Progress.cancel()`).
    private func perform<T: Sendable>(
        _ what: String, watch: Watch, cancellable: Bool = true, start: (Signal<T>) -> Progress?
    ) async throws -> T {
        guard camera != nil else { throw DeviceError.disconnected }
        let signal = Signal<T>()
        let id = ObjectIdentifier(signal)
        pendingOps[id] = { [weak signal] error in signal?.finish(.failure(error)) }
        defer { pendingOps[id] = nil }
        let progress = start(signal)
        let period: Duration
        let directory: URL?
        let stuck: String
        switch watch {
        case .fixed:
            (period, directory, stuck) = (Self.timeout, nil, "не отвечает 30 с")
        case .transfer(let dir):
            let limit = progress == nil && dir == nil ? Self.stallLimitWithoutSignals : Self.stallLimit
            let text = "не продвигается \(Self.describe(limit))"
            (period, directory, stuck) = (
                Self.stallPoll, dir,
                cancellable ? text : "\(text) — итог неизвестен, проверьте устройство")
        }
        let stall = StallWatch(
            progress: progress, directory: directory,
            limit: Self.stallLimit, limitWithoutSignals: Self.stallLimitWithoutSignals)
        do {
            return try await signal.wait(
                period: period, cancellable: cancellable, onCancel: { stall.cancel() }
            ) { [weak self] in
                if case .transfer = watch, self?.camera != nil, !stall.stalled(after: period) { return nil }
                stall.cancel()  // бросаем запрос — просим ImageCaptureCore его остановить
                guard let cam = self?.camera else { return DeviceError.disconnected }
                return cam.isAccessRestrictedAppleDevice
                    ? DeviceError.locked : DeviceError.service("ImageCaptureCore: \(what) \(stuck)")
            }
        } catch {
            throw deviceCause(of: error)
        }
    }

    /// Колбэк запроса часто сообщает об ошибке раньше, чем приходит событие об отключении или блокировке.
    private func deviceCause(of error: any Error) -> any Error {
        guard case .service? = error as? DeviceError else { return error }
        guard let camera else { return DeviceError.disconnected }
        return camera.isAccessRestrictedAppleDevice ? DeviceError.locked : error
    }

    /// «60 с», «10 мин».
    nonisolated static func describe(_ d: Duration) -> String {
        let s = d.components.seconds
        return s >= 60 && s % 60 == 0 ? "\(s / 60) мин" : "\(s) с"
    }

    private func thumbnail(of file: ICCameraFile, maxPixel: Int) async throws -> CGImage {
        let data: Data = try await perform("превью", watch: .fixed) { signal in
            file.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: maxPixel]) { @Sendable data, error in
                let r: Result<Data, any Error> = data.map { .success($0) }
                    ?? .failure(error.map(mapICCError) ?? DeviceError.service("пустое превью"))
                Task { @MainActor in signal.finish(r) }
            }
            return nil
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw DeviceError.service("не удалось декодировать превью") }
        return image
    }

    /// Оригинал во временную папку analysis → уменьшение → удаление папки (в любом исходе, в т. ч. таймаут).
    private func downsampledOriginal(of file: ICCameraFile, maxPixel: Int) async throws -> CGImage {
        let dir = try AppPaths.analysisCache().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await requestDownload(file, to: dir)
        // Декодирование полноразмерного оригинала — вне главного актора; ImageCaptureCore остаётся на нём.
        return try await Self.downsample(url, maxPixel: maxPixel, name: file.name ?? "?")
    }

    /// Уменьшает файл до длинной стороны `maxPixel` (с учётом ориентации) в пуле потоков, не на главном.
    @concurrent
    nonisolated static func downsample(_ url: URL, maxPixel: Int, name: String) async throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,  // декодировать до удаления файла
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { throw DeviceError.service("не удалось уменьшить оригинал: \(name)") }
        return image
    }

    /// Загрузка под именем, которого в `directory` ещё нет; результат проверяется на «не старый файл».
    private func downloadNewFile(_ file: ICCameraFile, to directory: URL) async throws -> URL {
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? [])
        let target = uniqueFilename(file.name ?? "file", existing: before)
        let url = try await requestDownload(file, to: directory, saveAs: target)
        guard !before.contains(url.lastPathComponent),
              url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL
        else { throw DeviceError.service("загрузка вернула существующий файл: \(url.lastPathComponent)") }
        return url
    }

    private func requestDownload(_ file: ICCameraFile, to directory: URL, saveAs: String? = nil) async throws -> URL {
        var options: [ICDownloadOption: Any] = [.downloadsDirectoryURL: directory, .overwrite: false]
        if let saveAs { options[.saveAsFilename] = saveAs }
        let saved: String = try await perform("загрузка \(file.name ?? "?")", watch: .transfer(downloadsTo: directory)) { signal in
            file.requestDownload(options: options) { @Sendable name, error in
                let r: Result<String, any Error> = error.map { .failure(mapICCError($0)) }
                    ?? name.map { .success($0) } ?? .failure(DeviceError.service("загрузка без имени файла"))
                Task { @MainActor in signal.finish(r) }
            }
        }
        return saved.hasPrefix("/") ? URL(filePath: saved) : directory.appending(path: saved)
    }

    // MARK: Подключение

    private func ensureReady() async throws {
        if let readyTask { return try await readyTask.value }
        let task = Task { try await self.open() }
        readyTask = task
        do { try await task.value } catch {
            if readyTask == task { readyTask = nil }
            throw error
        }
    }

    private func open() async throws {
        startBrowsing()
        let cam = try await findCamera()
        if cam.isAccessRestrictedAppleDevice { try await waitForAccess(cam) }
        cam.delegate = relay
        // До чтения каталога: иначе при «Перенос на Mac: Автоматически» придут JPEG/H.264 вместо оригиналов.
        cam.mediaPresentation = .originalAssets
        if !cam.hasOpenSession {
            catalogComplete = false
            try await openSession(cam)
        }
        if cam.mediaPresentation != .originalAssets { cam.mediaPresentation = .originalAssets }
        if cam.isAccessRestrictedAppleDevice { throw DeviceError.locked }
        if !catalogComplete { try await waitForCatalog() }
    }

    private func findCamera() async throws -> ICCameraDevice {
        for device in browser.devices ?? [] { deviceAdded(device) }
        if let camera { return camera }
        let signal = Signal<Void>()
        deviceSignal = signal
        defer { deviceSignal = nil }
        try await signal.wait(period: Self.timeout) { DeviceError.notFound }
        guard let camera else { throw DeviceError.notFound }
        return camera
    }

    /// Просит доступ и ждёт `cameraDeviceDidRemoveAccessRestriction`; 30 с без снятия — `.locked`.
    private func waitForAccess(_ cam: ICCameraDevice) async throws {
        let signal = Signal<Void>()
        accessSignal = signal
        defer { accessSignal = nil }
        lastAccessRequest = nil
        requestAccessIfRestricted()
        if !cam.isAccessRestrictedAppleDevice { return }
        try await signal.wait(period: Self.timeout) { [weak self] in
            guard let cam = self?.camera else { return DeviceError.disconnected }
            return cam.isAccessRestrictedAppleDevice ? DeviceError.locked : nil
        }
    }

    private func openSession(_ cam: ICCameraDevice) async throws {
        let signal = Signal<Void>()
        sessionSignal = signal
        defer { sessionSignal = nil }
        cam.requestOpenSession(options: nil) { @Sendable error in
            let result: Result<Void, any Error> = error.map { .failure(mapICCError($0)) } ?? .success(())
            Task { @MainActor in signal.finish(result) }
        }
        try await signal.wait(period: Self.timeout) { [weak self] in
            self?.camera?.isAccessRestrictedAppleDevice == true
                ? DeviceError.locked : DeviceError.service("ImageCaptureCore: сессия не открылась за 30 с")
        }
    }

    /// Ждёт `deviceDidBecomeReady(withCompleteContentCatalog:)`; падает, только если 30 с нет прогресса.
    private func waitForCatalog() async throws {
        let signal = Signal<Void>()
        catalogSignal = signal
        defer { catalogSignal = nil }
        lastCatalogProgress = nil
        try await signal.wait(period: Self.timeout) { [weak self] in
            guard let self, let cam = self.camera else { return DeviceError.disconnected }
            if cam.isAccessRestrictedAppleDevice { return DeviceError.locked }
            let now = (percent: Int(cam.contentCatalogPercentCompleted), count: cam.mediaFiles?.count ?? 0)
            defer { self.lastCatalogProgress = now }
            if let last = self.lastCatalogProgress, last == now {
                return DeviceError.service("ImageCaptureCore: каталог не загружается (\(now.percent)%)")
            }
            return nil
        }
    }

    // MARK: События ImageCaptureCore (главный актор, вызывает EventRelay)

    func deviceAdded(_ device: ICDevice) {
        guard let cam = device as? ICCameraDevice else { return }
        let matches = cameraMatches(serial: cam.serialNumberString, udid: udid)
        if !browsedCameras.contains(where: { $0.serial == cam.serialNumberString && $0.name == (cam.name ?? "") }) {
            browsedCameras.append(ICCCameraSummary(name: cam.name ?? "", serial: cam.serialNumberString, matchesUDID: matches))
        }
        photoLog.notice("deviceAdded serial=\(cam.serialNumberString ?? "-", privacy: .public) udid=\(self.udid, privacy: .public) matches=\(matches) haveCamera=\(self.camera != nil) restricted=\(cam.isAccessRestrictedAppleDevice)")
        guard matches, camera == nil else { return }
        camera = cam
        cam.delegate = relay
        requestAccessIfRestricted()
        deviceSignal?.finish(.success(()))
    }

    func deviceGone(_ device: ICDevice) {
        guard device === camera else { return }
        camera?.delegate = nil
        camera = nil
        resetSession(error: DeviceError.disconnected)
    }

    func sessionClosed(_ device: ICDevice) {
        guard device === camera else { return }
        resetSession(error: DeviceError.disconnected)
    }

    func catalogDidComplete(_ device: ICDevice) {
        guard device === camera else { return }
        catalogComplete = true
        catalogSignal?.finish(.success(()))
    }

    /// Блокировка прерывает подключение; запросы к файлам не обрываются (удаление может идти дальше) —
    /// если они встанут, их таймаут вернёт `.locked`.
    func accessRestricted(_ device: ICDevice) {
        guard device === camera else { return }
        readyTask = nil
        sessionSignal?.finish(.failure(DeviceError.locked))
        catalogSignal?.finish(.failure(DeviceError.locked))
    }

    func accessRestrictionRemoved(_ device: ICDevice) {
        guard device === camera else { return }
        accessSignal?.finish(.success(()))
    }

    private func resetSession(error: DeviceError) {
        catalogComplete = false
        catalogLost = true
        readyTask = nil
        entries = [:]
        catalogItems = []
        sessionSignal?.finish(.failure(error))
        catalogSignal?.finish(.failure(error))
        for fail in pendingOps.values { fail(error) }
    }
}

/// Удалённые файлы: по идентичности объекта, запасной вариант — имя + размер.
private struct DeletedFiles: Sendable {
    private let ids: Set<ObjectIdentifier>
    private let nameSize: Set<String>

    init(_ items: [ICCameraItem]) {
        ids = Set(items.map(ObjectIdentifier.init))
        nameSize = Set(items.compactMap { item in
            (item as? ICCameraFile).flatMap { f in f.name.map { "\($0)|\(f.fileSize)" } }
        })
    }

    var isEmpty: Bool { ids.isEmpty }

    func contains(_ file: ICCameraFile) -> Bool {
        ids.contains(ObjectIdentifier(file)) || file.name.map { nameSize.contains("\($0)|\(file.fileSize)") } == true
    }
}
