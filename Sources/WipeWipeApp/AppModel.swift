import DeviceAccess
import Foundation
import Observation
import WipeCore

enum PhotoFilter: Hashable, CaseIterable {
    case all, duplicates, similar, blurry, screenshots, utility, largeVideos

    var title: String {
        switch self {
        case .all: "Все"
        case .duplicates: "Дубли"
        case .similar: "Похожие"
        case .blurry: "Размытые"
        case .screenshots: "Скриншоты"
        case .utility: "Служебные"
        case .largeVideos: "Большие видео"
        }
    }
}

enum SidebarItem: Hashable {
    case overview, photos(PhotoFilter), apps, journal
}

@MainActor @Observable
final class AppModel {
    let session: DeviceSession
    let bridge: IMDBridge
    /// nil, если журнал не открылся (см. `journalError`): приложение остаётся пригодным для просмотра.
    let journal: JournalStore?
    let journalError: String?
    var settings: AppSettings { didSet { settings.save() } }
    var storage: StorageInfo?
    var photoBytes: Int64?
    var appBytes: Int64?
    var storageError: String?
    var selection: SidebarItem? = .overview

    @ObservationIgnored private var photoSources: [String: ImageCapturePhotoSource] = [:]
    @ObservationIgnored private var pendingSources: Set<String> = []
    @ObservationIgnored private var storageTask: Task<Void, Never>?
    @ObservationIgnored private var lastReadyUDID: String?

    init() {
        let bridge = IMDBridge()
        self.bridge = bridge
        self.settings = AppSettings.load()
        do {
            let dir = try AppPaths.applicationSupport()
            journal = try JournalStore(url: dir.appending(path: "journal.sqlite"))
            journalError = nil
        } catch {
            journal = nil
            journalError = "Журнал недоступен: \(error.localizedDescription)"
        }
        // Замыкание ссылается на модель через Box, чтобы не захватывать self до завершения init.
        let box = Box()
        session = DeviceSession(bridge: bridge, cameraStatus: { udid in box.model?.cameraStatus(for: udid) ?? .absent })
        box.model = self
    }

    private final class Box { weak var model: AppModel? }

    var deviceInfo: DeviceInfo? {
        if case .ready(let info, _) = session.state { return info }
        return nil
    }

    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        session.start()
        // Реакция на смену состояния: опрос идёт в DeviceSession, поэтому следим наблюдением.
        observeState()
    }

    private func observeState() {
        withObservationTracking {
            _ = session.state
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.stateChanged()
                self?.observeState()
            }
        }
    }

    private func stateChanged() {
        pruneSources()
        if let info = deviceInfo {
            if lastReadyUDID != info.udid {
                lastReadyUDID = info.udid
                refreshStorageInBackground()
            }
        } else {
            lastReadyUDID = nil
            storage = nil; photoBytes = nil; appBytes = nil
        }
    }

    func refreshStorageInBackground() {
        storageTask?.cancel()
        storageTask = Task { await refreshStorage() }
    }

    func refreshStorage() async {
        guard let udid = deviceInfo?.udid else { return }
        do {
            let info = try await bridge.storage(udid: udid)
            guard deviceInfo?.udid == udid else { return }
            storage = info
            storageError = nil
        } catch {
            guard deviceInfo?.udid == udid else { return }
            storage = nil
            storageError = "Не удалось получить ёмкость: \(error.localizedDescription)"
        }
    }

    // MARK: Кэш источников фото

    private func cameraStatus(for udid: String) -> CameraStatus {
        if let source = photoSources[udid] { return source.cameraStatus }
        guard pendingSources.insert(udid).inserted else { return .absent }
        Task { @MainActor in
            defer { pendingSources.remove(udid) }
            do {
                let media = try await bridge.mediaReadOnly(udid: udid)
                let source = ImageCapturePhotoSource(
                    udid: udid, media: media, deletionMode: DeviceFindings.photoDeletionMode)
                source.startBrowsing()
                // Устройство могло исчезнуть, пока шёл запрос.
                guard photoSourcesToKeep(for: session.state, cached: [udid]).contains(udid) else { return }
                photoSources[udid] = source
            } catch {
                // Остаёмся absent; повтор на следующем опросе.
            }
        }
        return .absent
    }

    /// Убирает источники устройств, которых больше нет (только при noDevice/choose).
    private func pruneSources() {
        let keep = photoSourcesToKeep(for: session.state, cached: Set(photoSources.keys))
        for udid in photoSources.keys where !keep.contains(udid) { photoSources[udid] = nil }
    }
}
