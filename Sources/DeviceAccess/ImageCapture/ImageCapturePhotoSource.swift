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
@MainActor
public final class ImageCapturePhotoSource: PhotoSource {
    public nonisolated let deletionMode: DeletionMode
    private let udid: String
    private let media: any ReadOnlyRemoteFileSystem
    /// Ожидание камеры и открытия сессии; для каталога — максимум без прогресса.
    static let timeout: Duration = .seconds(30)

    private let browser = ICDeviceBrowser()
    private let relay = EventRelay()
    private var camera: ICCameraDevice?
    private var catalogComplete = false
    private var readyTask: Task<Void, any Error>?
    private var deviceSignal: Signal?
    private var sessionSignal: Signal?
    private var catalogSignal: Signal?
    private var lastCatalogProgress: (percent: Int, count: Int)?

    private struct Entry {
        let file: ICCameraFile
        /// Не-медиа спутники (AAE/XMP), которых нет в `mediaFiles`.
        let attachments: [ICCameraFile]
        let item: PhotoItem
    }
    private var entries: [PhotoKey: Entry] = [:]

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

    public func download(_ item: PhotoItem, to directory: URL) async throws -> URL {
        let entry = try entry(for: item)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = try await requestDownload(entry.file, to: directory)
        for attachment in entry.attachments {
            _ = try await requestDownload(attachment, to: directory)
        }
        return url
    }

    public func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey> {
        let targets = try items.map { try entry(for: $0) }
        guard !targets.isEmpty else { return [] }
        guard let cam = camera else { throw DeviceError.disconnected }
        if cam.isAccessRestrictedAppleDevice { throw DeviceError.locked }
        if cam.isLocked { throw DeviceError.service("камера запрещает удаление (isLocked)") }
        guard cam.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue) else {
            throw DeviceError.service("камера не поддерживает удаление файлов")
        }
        let files = targets.flatMap { [$0.file] + $0.attachments }
        let deleted: DeletedFiles = try await withCheckedThrowingContinuation { c in
            _ = cam.requestDeleteFiles(
                files,
                deleteFailed: { @Sendable _ in },
                completion: { @Sendable result, error in
                    let ok = DeletedFiles(result[.successful] ?? [])
                    if ok.isEmpty, let error { c.resume(throwing: mapICCError(error)) } else { c.resume(returning: ok) }
                })
        }
        var keys = Set<PhotoKey>()
        for t in targets where deleted.contains(t.file) {
            keys.insert(t.item.key)
            entries[t.item.key] = nil
        }
        return keys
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

    /// Превью ровно как его отдаёт iPhone, без запасного пути через оригинал.
    public func deviceThumbnail(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        try await thumbnail(of: try entry(for: item).file, maxPixel: maxPixel)
    }

    // MARK: Каталог

    private func rebuildEntries(files: [ICCameraFile], index: DCIMIndex) -> [PhotoItem] {
        struct Part { let file: ICCameraFile; let group: String?; let attachments: [ICCameraFile] }
        let listed = Set(files.map(ObjectIdentifier.init))
        var parts: [Part] = []
        for file in files {
            let sidecars = (file.sidecarFiles ?? []).compactMap { $0 as? ICCameraFile }
                .filter { !listed.contains(ObjectIdentifier($0)) }
            let mediaSidecars = sidecars.filter { isMediaUTI($0.uti ?? "") }
            let attachments = sidecars.filter { !isMediaUTI($0.uti ?? "") }
            // Медиа-спутник (например, MOV Live Photo, если его нет в mediaFiles) — отдельный элемент той же группы.
            let group = file.groupUUID ?? (mediaSidecars.isEmpty ? nil : "sidecar:\(Self.key(of: file))")
            parts.append(Part(file: file, group: group, attachments: attachments))
            parts += mediaSidecars.map { Part(file: $0, group: group, attachments: []) }
        }
        let kinds = assignKinds(parts.map { (uti: $0.file.uti ?? "public.data", groupID: $0.group) })
        var result: [PhotoItem] = []
        entries = [:]
        for (part, kind) in zip(parts, kinds) {
            guard let name = part.file.name else { continue }
            let key = Self.key(of: part.file)
            guard entries[key] == nil else { continue }  // повтор того же файла
            let uti = part.file.uti ?? "public.data"
            let item = PhotoItem(
                key: key, dcimPath: index.path(name: name, size: key.size), uti: uti,
                pixelWidth: part.file.width, pixelHeight: part.file.height,
                durationSeconds: isVideoUTI(uti) ? part.file.duration : nil,
                groupID: part.group, kind: kind)
            entries[key] = Entry(file: part.file, attachments: part.attachments, item: item)
            result.append(item)
        }
        return result
    }

    private static func key(of file: ICCameraFile) -> PhotoKey {
        PhotoKey(
            name: file.name ?? "",
            size: Int64(file.fileSize),
            created: file.creationDate ?? file.fileCreationDate ?? file.exifCreationDate ?? Date(timeIntervalSince1970: 0))
    }

    private func entry(for item: PhotoItem) throws -> Entry {
        guard let e = entries[item.key] else {
            throw DeviceError.service("фото не из текущего каталога: \(item.key.name)")
        }
        return e
    }

    // MARK: Превью и загрузка

    private func thumbnail(of file: ICCameraFile, maxPixel: Int) async throws -> CGImage {
        let data: Data = try await withCheckedThrowingContinuation { c in
            file.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: maxPixel]) { @Sendable data, error in
                if let data { c.resume(returning: data) } else {
                    c.resume(throwing: error.map(mapICCError) ?? DeviceError.service("пустое превью"))
                }
            }
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw DeviceError.service("не удалось декодировать превью") }
        return image
    }

    /// Оригинал во временную папку analysis → уменьшение → удаление файла (в любом исходе).
    private func downsampledOriginal(of file: ICCameraFile, maxPixel: Int) async throws -> CGImage {
        let dir = try AppPaths.analysisCache().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await requestDownload(file, to: dir)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,  // декодировать до удаления файла
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { throw DeviceError.service("не удалось уменьшить оригинал: \(file.name ?? "?")") }
        return image
    }

    private func requestDownload(_ file: ICCameraFile, to directory: URL) async throws -> URL {
        let saved: String = try await withCheckedThrowingContinuation { c in
            _ = file.requestDownload(options: [.downloadsDirectoryURL: directory, .overwrite: false]) { @Sendable name, error in
                if let error { c.resume(throwing: mapICCError(error)) } else if let name { c.resume(returning: name) } else {
                    c.resume(throwing: DeviceError.service("загрузка без имени файла"))
                }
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
        if !browser.isBrowsing { browser.start() }
        let cam = try await findCamera()
        if cam.isAccessRestrictedAppleDevice { throw DeviceError.locked }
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
        let signal = Signal()
        deviceSignal = signal
        defer { deviceSignal = nil }
        try await signal.wait(period: Self.timeout) { DeviceError.notFound }
        guard let camera else { throw DeviceError.notFound }
        return camera
    }

    private func openSession(_ cam: ICCameraDevice) async throws {
        let signal = Signal()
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
        let signal = Signal()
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

    // MARK: События ImageCaptureCore (главный актор)

    fileprivate func deviceAdded(_ device: ICDevice) {
        guard let cam = device as? ICCameraDevice else { return }
        let matches = cameraMatches(serial: cam.serialNumberString, udid: udid)
        if !browsedCameras.contains(where: { $0.serial == cam.serialNumberString && $0.name == (cam.name ?? "") }) {
            browsedCameras.append(ICCCameraSummary(name: cam.name ?? "", serial: cam.serialNumberString, matchesUDID: matches))
        }
        guard matches, camera == nil else { return }
        camera = cam
        deviceSignal?.finish(.success(()))
    }

    fileprivate func deviceGone(_ device: ICDevice) {
        guard device === camera else { return }
        camera?.delegate = nil
        camera = nil
        resetSession(error: DeviceError.disconnected)
    }

    fileprivate func sessionClosed(_ device: ICDevice) {
        guard device === camera else { return }
        resetSession(error: DeviceError.disconnected)
    }

    fileprivate func catalogDidComplete(_ device: ICDevice) {
        guard device === camera else { return }
        catalogComplete = true
        catalogSignal?.finish(.success(()))
    }

    fileprivate func accessRestricted(_ device: ICDevice) {
        guard device === camera else { return }
        readyTask = nil
        sessionSignal?.finish(.failure(DeviceError.locked))
        catalogSignal?.finish(.failure(DeviceError.locked))
    }

    private func resetSession(error: DeviceError) {
        catalogComplete = false
        readyTask = nil
        entries = [:]
        sessionSignal?.finish(.failure(error))
        catalogSignal?.finish(.failure(error))
    }
}

// MARK: - Вспомогательное

func mapICCError(_ error: any Error) -> DeviceError {
    let ns = error as NSError
    return .service("ImageCaptureCore \(ns.domain) \(ns.code): \(ns.localizedDescription)")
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

/// Одноразовый сигнал: продолжение возобновляется ровно один раз (успех, ошибка события или таймаут).
@MainActor
private final class Signal {
    private var continuation: CheckedContinuation<Void, any Error>?
    private var outcome: Result<Void, any Error>?

    func finish(_ result: Result<Void, any Error>) {
        guard outcome == nil else { return }
        outcome = result
        continuation?.resume(with: result)
        continuation = nil
    }

    /// Каждые `period` вызывает `onTimeout`: nil — ждать ещё период, ошибка — завершить ею.
    func wait(period: Duration, onTimeout: @escaping @MainActor () -> (any Error)?) async throws {
        let watchdog = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: period)
                guard !Task.isCancelled, let self, self.outcome == nil else { return }
                if let error = onTimeout() {
                    self.finish(.failure(error))
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        if let outcome { return try outcome.get() }
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
}

private struct UncheckedBox<T>: @unchecked Sendable { let value: T }

/// Делегат браузера и камеры. ImageCaptureCore держит делегатов как unowned(unsafe), поэтому
/// реле живёт столько же, сколько источник, и пересылает события на главный актор.
@MainActor
private final class EventRelay: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    weak var owner: ImageCapturePhotoSource?

    nonisolated private func forward(_ device: ICDevice, _ body: @escaping @MainActor (ImageCapturePhotoSource, ICDevice) -> Void) {
        let box = UncheckedBox(value: device)
        let work = UncheckedBox(value: body)
        if Thread.isMainThread {
            MainActor.assumeIsolated { if let owner = self.owner { work.value(owner, box.value) } }
        } else {
            Task { @MainActor in if let owner = self.owner { work.value(owner, box.value) } }
        }
    }

    // ICDeviceBrowserDelegate
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        forward(device) { $0.deviceAdded($1) }
    }
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        forward(device) { $0.deviceGone($1) }
    }

    // ICDeviceDelegate
    nonisolated func didRemove(_ device: ICDevice) { forward(device) { $0.deviceGone($1) } }
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {}
    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        forward(device) { $0.sessionClosed($1) }
    }

    // ICCameraDeviceDelegate
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        forward(device) { $0.catalogDidComplete($1) }
    }
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        forward(device) { $0.accessRestricted($1) }
    }
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDevice(
        _ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: (any Error)?
    ) {}
    nonisolated func cameraDevice(
        _ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem,
        error: (any Error)?
    ) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
}
