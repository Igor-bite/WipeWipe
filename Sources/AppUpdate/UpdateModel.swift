import Foundation
import Observation

/// Обновление из GitHub Releases: проверка, скачивание, сверка подписи, замена приложения и перезапуск.
/// Пока идёт операция с iPhone, не ставится: выход оборвал бы её.
@MainActor @Observable
public final class UpdateModel {
    public enum State: Equatable, Sendable {
        case idle, checking, upToDate
        case available(UpdateOffer)
        case downloading(UpdateOffer, progress: Double)
        case verifying(UpdateOffer)
        /// Скачано и проверено; ждёт, когда можно поставить.
        case ready(UpdateOffer, VerifiedUpdate)
        case installing(UpdateOffer)
        case failed(String, offer: UpdateOffer?)
    }

    enum Keys {
        static let autoCheck = "autoCheckUpdates"
        static let lastCheck = "lastUpdateCheck"
        static let dismissed = "dismissedUpdateVersion"
    }

    public private(set) var state: State = .idle
    public private(set) var lastCheck: Date?
    public private(set) var dismissedVersion: String?
    public var autoCheck: Bool { didSet { defaults.set(autoCheck, forKey: Keys.autoCheck) } }

    /// nil — сборка без версии (`swift run`): обновлять нечего.
    public let currentVersion: AppVersion?
    @ObservationIgnored private let appURL: URL
    @ObservationIgnored private let appName: String
    @ObservationIgnored private let feed: any ReleaseFetching
    @ObservationIgnored private let downloader: any UpdateDownloading
    @ObservationIgnored private let verifier: any UpdateVerifying
    @ObservationIgnored private let installer: any BundleInstalling
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let downloadDirectory: URL
    @ObservationIgnored private let isAppBusy: @MainActor () -> Bool
    @ObservationIgnored private let location: @MainActor (URL) -> InstallConditions
    @ObservationIgnored private let terminate: @MainActor () -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var schedule: Task<Void, Never>?
    private var place: InstallConditions

    public init(
        currentVersion: AppVersion?, appURL: URL, appName: String,
        feed: any ReleaseFetching, downloader: any UpdateDownloading,
        verifier: any UpdateVerifying, installer: any BundleInstalling,
        defaults: UserDefaults, downloadDirectory: URL = UpdateFiles.directory,
        isAppBusy: @escaping @MainActor () -> Bool,
        location: @escaping @MainActor (URL) -> InstallConditions = { InstallLocation.conditions(for: $0) },
        terminate: @escaping @MainActor () -> Void, now: @escaping () -> Date = Date.init
    ) {
        self.currentVersion = currentVersion
        self.appURL = appURL
        self.appName = appName
        self.feed = feed
        self.downloader = downloader
        self.verifier = verifier
        self.installer = installer
        self.defaults = defaults
        self.downloadDirectory = downloadDirectory
        self.isAppBusy = isAppBusy
        self.location = location
        self.terminate = terminate
        self.now = now
        autoCheck = defaults.object(forKey: Keys.autoCheck) as? Bool ?? true
        lastCheck = defaults.object(forKey: Keys.lastCheck) as? Date
        dismissedVersion = defaults.string(forKey: Keys.dismissed)
        place = location(appURL)
    }

    /// Настоящий обновлятор запущенного приложения.
    public static func live(defaults: UserDefaults, isAppBusy: @escaping @MainActor () -> Bool, terminate: @escaping @MainActor () -> Void) -> UpdateModel {
        let bundle = Bundle.main, name = "WipeWipe"
        let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
        let agent = "\(name)/\(version?.description ?? "dev")"
        // Новая версия должна быть подписана тем же разработчиком и нотаризована. Без своей подписи
        // сравнивать не с чем — «never» не выполняется никогда.
        let requirement = CodeIdentity.runningRequirement().map { "(\($0)) and notarized" } ?? "never"
        return UpdateModel(
            currentVersion: version, appURL: bundle.bundleURL, appName: name,
            feed: ReleaseFeed(userAgent: agent), downloader: UpdateDownloader(userAgent: agent),
            verifier: UpdateVerifier(appName: name, bundleIdentifier: bundle.bundleIdentifier ?? "", requirement: requirement),
            installer: BundleInstaller(), defaults: defaults, isAppBusy: isAppBusy, terminate: terminate)
    }

    // MARK: Состояние

    public var offer: UpdateOffer? {
        switch state {
        case .available(let o), .downloading(let o, _), .verifying(let o), .ready(let o, _), .installing(let o): o
        case .failed(_, let o): o
        case .idle, .checking, .upToDate: nil
        }
    }

    /// Почему поставить сейчас нельзя; nil — можно.
    public var block: UpdateBlock? {
        var conditions = place
        conditions.appIsBusy = isAppBusy()
        return updateBlock(conditions)
    }

    /// Показывать предложение в главном окне.
    public var showsBanner: Bool { offer.map { $0.version.description != dismissedVersion } ?? false }

    public var isWorking: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing: true
        case .idle, .upToDate, .available, .ready, .failed: false
        }
    }

    public var statusText: String {
        switch state {
        case .idle: "Обновления ещё не проверялись"
        case .checking: "Проверяю обновления…"
        case .upToDate: "Установлена последняя версия"
        case .available(let o): "Доступна версия \(o.version)"
        case .downloading(let o, let p): "Скачиваю версию \(o.version): \(Int(p * 100)) %"
        case .verifying: "Проверяю подпись…"
        case .ready(let o, _): "Версия \(o.version) скачана и проверена"
        case .installing: "Перезапускаю…"
        case .failed(let message, _): "Не удалось обновить: \(message)"
        }
    }

    // MARK: Действия

    /// Сбой автоматической проверки не показывается и не прячет уже найденное обновление.
    public func check(userInitiated: Bool) async {
        guard !isWorking, let currentVersion else { return }
        let previous = state
        if userInitiated {
            state = .checking
            dismissedVersion = nil
        }
        let started = state
        do {
            let release = try await feed.latestRelease()
            lastCheck = now()
            defaults.set(lastCheck, forKey: Keys.lastCheck)
            // Пока GitHub отвечал, началось обновление: его состояние важнее.
            guard state == started else { return }
            guard let offer = try updateOffer(for: release, appName: appName, current: currentVersion) else {
                state = .upToDate
                return
            }
            if case .ready(let staged, _) = previous, staged.version == offer.version { state = previous }
            else { state = .available(offer) }
        } catch {
            guard state == started else { return }
            state = userInitiated ? .failed(Self.text(error), offer: previous.offerIfAny) : previous
        }
    }

    /// Скачивает, проверяет и ставит предложенную версию.
    public func update() async {
        guard !isWorking, let offer else { return }
        if case .ready = state { return install() }
        state = .downloading(offer, progress: 0)
        do {
            let file = try await downloader.download(offer.asset, into: downloadDirectory) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .downloading(offer, _) = self.state else { return }
                    self.state = .downloading(offer, progress: fraction)
                }
            }
            state = .verifying(offer)
            let verifier = verifier, appURL = appURL
            let verified = try await Task.detached {
                try verifier.verify(archive: file, offer: offer, installedApp: appURL)
            }.value
            try? FileManager.default.removeItem(at: file)
            state = .ready(offer, verified)
            install()
        } catch {
            state = .failed(Self.text(error), offer: offer)
        }
    }

    /// Заменяет приложение проверенной версией и выходит; новую запускает отдельный процесс.
    private func install() {
        guard case .ready(let offer, let verified) = state else { return }
        place = location(appURL)
        guard block == nil else { return }
        do {
            // Папка могла ждать часами: проверить ещё раз прямо перед заменой.
            try verifier.recheck(verified)
            state = .installing(offer)
            try installer.replace(installed: appURL, with: verified.appURL)
            try? FileManager.default.removeItem(at: verified.stagingDirectory)
            try installer.relaunch(appURL, afterExitOf: getpid())
        } catch {
            try? FileManager.default.removeItem(at: verified.stagingDirectory)
            state = .failed(Self.text(error), offer: offer)
            return
        }
        terminate()
    }

    /// Не напоминать в окне об этой версии.
    public func dismiss() {
        guard let offer else { return }
        dismissedVersion = offer.version.description
        defaults.set(dismissedVersion, forKey: Keys.dismissed)
    }

    /// Первая проверка через 10 с после запуска, дальше раз в сутки.
    public func startSchedule() {
        guard schedule == nil, currentVersion != nil else { return }
        schedule = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                guard let self else { return }
                if autoCheck, UpdateSchedule.isDue(lastCheck: lastCheck, now: now()) { await check(userInitiated: false) }
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    static func text(_ error: any Error) -> String {
        switch error {
        case UpdateVerifyError.checksumMismatch, UpdateDownloadError.sizeMismatch, UpdateVerifyError.unpackFailed:
            "архив повреждён"
        case UpdateVerifyError.signatureRejected: "подпись не совпадает с установленной версией"
        case is UpdateVerifyError, is UpdateFeedError: "в релизе нет подходящей сборки"
        case ReleaseFeedError.rateLimited: "GitHub временно ограничил запросы, попробуйте позже"
        case is ReleaseFeedError, is UpdateDownloadError, is URLError: "нет связи с GitHub"
        default: error.localizedDescription
        }
    }
}

private extension UpdateModel.State {
    var offerIfAny: UpdateOffer? {
        switch self {
        case .available(let o), .ready(let o, _): o
        case .failed(_, let o): o
        default: nil
        }
    }
}

extension UpdateBlock {
    public var text: String {
        switch self {
        case .notDeveloperID: "Это сборка для разработки: обновляется только подписанная версия."
        case .notInstalled: "WipeWipe запущен не из папки «Программы». Перенесите его туда и запустите снова."
        case .notWritable(let folder): "Нет прав на запись в «\(folder)». Скачайте версию со страницы релиза."
        case .appIsBusy: "Обновление поставится, когда закончится операция с iPhone."
        }
    }
}
