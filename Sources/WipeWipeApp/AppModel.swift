import DeviceAccess
import Foundation
import Observation
import WipeCore

enum PhotoFilter: Hashable, CaseIterable {
    case all, duplicates, similar, blurry, screenshots, utility, largeVideos

    /// Вид находок подпункта; nil — «Все».
    var findingKind: FindingKind? {
        switch self {
        case .all: nil
        case .duplicates: .duplicates
        case .similar: .similar
        case .blurry: .blurry
        case .screenshots: .screenshots
        case .utility: .utility
        case .largeVideos: .largeVideos
        }
    }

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
    private(set) var journalError: String?
    var settings: AppSettings {
        didSet {
            settings.save()
            analysis.setLargeVideoBytes(settings.largeVideoBytes)
        }
    }
    var storage: StorageInfo?
    var photoBytes: Int64?
    var appBytes: Int64?
    var storageError: String?
    var selection: SidebarItem? = .overview
    /// Итоги журнала и записи; nil/пусто, пока не прочитаны (или журнала нет). Читаются вне главного актора.
    var journalTotals: JournalTotals?
    var journalEntries: [JournalEntry] = []

    /// Каталог фото текущего iPhone (`photosUDID`); пусто, пока не загружен.
    var photos: [PhotoItem] = []
    var photosUDID: String?
    var photosLoading = false
    var photosError: String?
    /// Название идущей операции над фото (одна за раз); nil — свободно.
    var photoOperation: String?
    /// Сводка последней операции (показывается alert'ом).
    var photoOperationResult: PhotoOperationResult?

    /// Приложения текущего iPhone (`appsUDID`); пусто, пока не загружены.
    var apps: [AppInfo] = []
    var appsUDID: String?
    var appsLoading = false
    var appsError: String?
    /// Название идущей операции над приложениями; nil — свободно.
    var appOperation: String?
    var appOperationResult: AppOperationResult?
    /// Деревья Documents приложений с включённым доступом к файлам (по bundleID), читаются при раскрытии.
    var appFileTrees: [String: AppFileTreeState] = [:]
    @ObservationIgnored var appFilesLoading: Set<String> = []
    @ObservationIgnored var appTask: Task<Void, Never>?
    @ObservationIgnored private(set) lazy var appIcons = AppIconLoader(bridge: bridge)

    /// Превью сетки: кэш в памяти + не больше 4 запросов к iPhone одновременно (общий лимит с анализом).
    @ObservationIgnored let thumbnails: ThumbnailLoader
    /// Анализ фото и находки; без индекса (`index.sqlite` не открылся) — недоступен, остальное работает.
    let analysis: AnalysisRunner
    /// Подборка к удалению из находок.
    let basket = DeletionBasket()
    @ObservationIgnored var photoTask: Task<Void, Never>?
    @ObservationIgnored private var photosLoadTask: Task<Void, Never>?
    @ObservationIgnored private var photosReloadRequested = false
    @ObservationIgnored private(set) var photoBackends: [String: PhotoBackend] = [:]
    @ObservationIgnored private var pendingSources: Set<String> = []
    @ObservationIgnored private var storageTask: Task<Void, Never>?
    @ObservationIgnored private var lastReadyUDID: String?
    /// iPhone, для которого загружен каталог анализа и подборки (переживает блокировку).
    @ObservationIgnored private var analyzedUDID: String?

    init() {
        let bridge = IMDBridge()
        self.bridge = bridge
        let settings = AppSettings.load()
        self.settings = settings
        do {
            let dir = try AppPaths.applicationSupport()
            journal = try JournalStore(url: dir.appending(path: "journal.sqlite"))
            journalError = nil
        } catch {
            journal = nil
            journalError = "Журнал недоступен: \(error.localizedDescription)"
        }
        // Замыкания ссылаются на модель через Box, чтобы не захватывать self до завершения init.
        let box = Box()
        let thumbnails = ThumbnailLoader()
        self.thumbnails = thumbnails
        var config = AnalysisConfig.default
        config.largeVideoBytes = settings.largeVideoBytes
        let index: IndexStore?
        let indexError: String?
        do {
            index = try IndexStore(url: try AppPaths.applicationSupport().appending(path: "index.sqlite"))
            indexError = nil
        } catch {
            index = nil
            indexError = "Анализ недоступен: индекс не открылся (\(error.localizedDescription))"
        }
        let maxPixel = config.analysisMaxPixel
        let limiter = thumbnails.limiter
        analysis = AnalysisRunner(index: index, unavailableReason: indexError, config: config) { item in
            guard let source = await MainActor.run(body: { box.model?.currentPhotoBackend?.source }) else {
                throw DeviceError.disconnected
            }
            return try await limiter.run { try await source.analysisImage(for: item, maxPixel: maxPixel) }
        }
        session = DeviceSession(bridge: bridge, cameraStatus: { udid in box.model?.cameraStatus(for: udid) ?? .absent })
        box.model = self
        analysis.onFindings = { [basket] in basket.apply(findings: $0) }
    }

    @MainActor private final class Box { weak var model: AppModel? }

    /// Камера ImageCaptureCore + DCIM только для чтения (сверка копий) одного iPhone.
    struct PhotoBackend {
        let source: ImageCapturePhotoSource
        let media: any ReadOnlyRemoteFileSystem
    }

    var deviceInfo: DeviceInfo? {
        if case .ready(let info, _) = session.state { return info }
        return nil
    }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var journalGeneration = 0

    func start() {
        guard !started else { return }
        started = true
        // Операции возможны только после восстановления журнала и уборки остатков после аварии:
        // сначала они, потом опрос iPhone.
        let archiveRoot = settings.archiveRoot
        Task {
            await Task.detached {
                StaleTemporaries.remove(archiveRoot: archiveRoot, analysisCache: try? AppPaths.analysisCache())
            }.value
            await reconcileJournalAtLaunch()
            session.start()
            // Реакция на смену состояния: опрос идёт в DeviceSession, поэтому следим наблюдением.
            observeState()
        }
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
        if appsUDID != nil, appsUDID != deviceInfo?.udid {
            apps = []; appsUDID = nil; appsError = nil; appBytes = nil
            appFileTrees = [:]
            appIcons.reset()
        }
        if photosUDID != nil, photosUDID != deviceInfo?.udid {
            photos = []; photosUDID = nil; photosError = nil; photoBytes = nil
        }
        switch analysisStateAction(for: session.state, analyzedUDID: analyzedUDID) {
        case .keep: break
        case .cancel: analysis.cancel()
        case .reset:
            analyzedUDID = nil
            analysis.reset()
            basket.reset()
        }
    }

    /// При запуске: прерванные удаления → «ошибка», ожидающие очистки старше 30 дней → «освобождено» (iOS сам
    /// чистит альбом); затем читает журнал. Возвращается, когда всё закончено.
    private func reconcileJournalAtLaunch() async {
        guard let journal else { return }
        let failure: String? = await Task.detached {
            do {
                _ = try journal.reconcileInterrupted(note: RussianCopy.interruptedNote)
                try journal.markPendingFreed(olderThan: Date().addingTimeInterval(-30 * 24 * 3600))
                return nil
            } catch {
                return "Журнал: не удалось восстановить прерванные записи: \(error.localizedDescription)"
            }
        }.value
        if let failure { journalError = failure }
        await refreshJournal()
    }

    /// Перечитывает журнал вне главного актора; вызывается после каждой операции.
    func refreshJournal() async {
        guard let journal else { return }
        journalGeneration += 1
        let generation = journalGeneration
        let result: Result<(JournalTotals, [JournalEntry]), Error> = await Task.detached {
            Result { (try journal.totals(), try journal.all()) }
        }.value
        guard generation == journalGeneration else { return }   // пришёл более свежий запрос
        switch result {
        case .success(let (totals, entries)):
            journalTotals = totals
            journalEntries = entries
        case .failure(let error):
            journalError = "Журнал: не удалось прочитать записи: \(error.localizedDescription)"
        }
    }

    /// «Я очистил альбом»: все ожидающие записи становятся освобождёнными.
    func markRecentlyDeletedCleared() {
        guard let journal else { return }
        Task {
            let failure: String? = await Task.detached {
                do { try journal.markPendingFreed(olderThan: nil); return nil } catch {
                    return "Журнал: не удалось отметить очистку альбома: \(error.localizedDescription)"
                }
            }.value
            if let failure { journalError = failure }
            await refreshJournal()
            await refreshStorage()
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
        if let backend = photoBackends[udid] {
            let status = backend.source.cameraStatus
            if status == .restricted { backend.source.requestAccessIfRestricted() }
            return status
        }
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
                photoBackends[udid] = PhotoBackend(source: source, media: media)
            } catch {
                // Остаёмся absent; повтор на следующем опросе.
            }
        }
        return .absent
    }

    /// Убирает источники устройств, которых больше нет (только при noDevice/choose).
    private func pruneSources() {
        let keep = photoSourcesToKeep(for: session.state, cached: Set(photoBackends.keys))
        for udid in photoBackends.keys where !keep.contains(udid) { photoBackends[udid] = nil }
    }

    // MARK: Фото

    /// Источник фото текущего iPhone, если камера уже готова.
    var currentPhotoBackend: PhotoBackend? {
        guard case .ready(let info, photosAvailable: true) = session.state else { return nil }
        return photoBackends[info.udid]
    }

    /// Перечитывает каталог; `photoBytes` — сумма размеров. Если загрузка уже идёт, после неё будет
    /// ещё одна (её данные могли устареть, например, после удаления); возврат — когда обе закончатся.
    func loadPhotos() async {
        if let running = photosLoadTask {
            photosReloadRequested = true
            await running.value
            return
        }
        let task = Task {
            photosLoading = true
            repeat {
                photosReloadRequested = false
                await loadPhotosOnce()
            } while photosReloadRequested
            photosLoading = false
            photosLoadTask = nil
        }
        photosLoadTask = task
        await task.value
    }

    /// Загружает каталог, если для текущего iPhone он ещё не загружен (и не грузится).
    func loadPhotosIfNeeded() async {
        guard let udid = deviceInfo?.udid, photosUDID != udid, !photosLoading else { return }
        await loadPhotos()
    }

    private func loadPhotosOnce() async {
        guard let udid = deviceInfo?.udid, let backend = currentPhotoBackend else { return }
        thumbnails.forgetFailures()
        do {
            let items = try await backend.source.catalog()
            guard deviceInfo?.udid == udid else { return }
            // Тот же набор фото того же iPhone и анализ уже идёт/закончен — не перезапускать.
            let unchanged = analyzedUDID == udid && analysis.phase != .idle
                && Set(items.map(\.key)) == Set(photos.map(\.key))
            photos = items
            photosUDID = udid
            photoBytes = items.reduce(0) { $0 + $1.key.size }
            photosError = nil
            basket.update(catalog: items)
            analyzedUDID = udid
            if !unchanged { analysis.start(photos: items) }
        } catch {
            guard deviceInfo?.udid == udid else { return }
            photosError = "Не удалось прочитать фото: \(RussianCopy.operationError(error))"
        }
    }
}
