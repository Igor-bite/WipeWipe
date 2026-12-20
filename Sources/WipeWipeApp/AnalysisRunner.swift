import CoreGraphics
import Foundation
import Observation
import WipeCore

/// Анализ фото текущего iPhone поверх `AnalysisPipeline`: только то, чего нет в индексе, по 4 фото
/// параллельно, отменяемо (уже посчитанное остаётся в индексе). Находки пересчитываются вне главного актора
/// в начале прогона, каждые `recomputeEvery` обработанных фото и в конце.
@MainActor @Observable
final class AnalysisRunner {
    enum Phase { case idle, running, finished }

    static let recomputeEvery = 200

    private(set) var phase: Phase = .idle
    /// nil — анализ не идёт.
    private(set) var progress: (done: Int, total: Int)?
    /// Сколько фото последнего прогона не удалось проанализировать (повтор — при следующем прогоне).
    private(set) var skipped = 0
    private(set) var findings: [FindingGroup] = [] { didSet { onFindings?(findings) } }
    /// Сбой последнего прогона или пересчёта находок («Ошибка анализа: …»); nil — сбоя нет.
    private(set) var lastError: String?
    /// Вызывается при каждом применении находок (сверка подборки).
    @ObservationIgnored var onFindings: (([FindingGroup]) -> Void)?
    /// Почему анализ недоступен совсем (индекс не открылся); nil — доступен.
    let unavailableReason: String?

    @ObservationIgnored private let index: IndexStore?
    @ObservationIgnored private let imageFor: AnalysisPipeline.ImageProvider
    @ObservationIgnored private(set) var config: AnalysisConfig
    @ObservationIgnored private var photos: [PhotoItem] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Растёт при каждом прогоне и сбросе: результаты прежних прогонов отбрасываются.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lastRecomputeAt = 0
    @ObservationIgnored private var computeSeq = 0
    @ObservationIgnored private var appliedSeq = 0
    @ObservationIgnored private var computing = false
    @ObservationIgnored private var computeAgain = false

    init(
        index: IndexStore?, unavailableReason: String?, config: AnalysisConfig,
        imageFor: @escaping AnalysisPipeline.ImageProvider
    ) {
        self.index = index
        self.unavailableReason = unavailableReason
        self.config = config
        self.imageFor = imageFor
    }

    /// Запускает прогон в фоне, отменив предыдущий.
    func start(photos: [PhotoItem]) {
        task?.cancel()
        task = Task { await run(photos: photos) }
    }

    func run(photos: [PhotoItem]) async {
        guard let index else { return }
        generation += 1
        let gen = generation
        self.photos = photos
        phase = .running
        progress = (0, 0)
        skipped = 0
        lastError = nil
        lastRecomputeAt = 0
        refreshFindings()  // сразу показать то, что уже есть в индексе
        let pipeline = AnalysisPipeline(index: index, imageFor: imageFor)
        do {
            let result = try await pipeline.run(photos) { [weak self] p in await self?.handle(p, generation: gen) }
            guard gen == generation else { return }
            skipped = result.skipped
            await computeFindings()
            guard gen == generation else { return }
            phase = .finished
            progress = nil
        } catch {
            // Уже записанное остаётся в индексе. Отменённый извне прогон состояние не трогает (его сбросил
            // тот, кто отменил); иначе это сбой (например, чтения индекса) — показать его.
            guard gen == generation else { return }
            if !(error is CancellationError) { lastError = Self.errorText(error) }
            phase = .idle
            progress = nil
        }
    }

    /// Останавливает прогон; находки остаются.
    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        progress = nil
        if phase == .running { phase = .idle }
    }

    /// Смена/отключение iPhone: остановить и забыть находки.
    func reset() {
        cancel()
        photos = []
        findings = []
        lastError = nil
        phase = .idle
    }

    private static func errorText(_ error: any Error) -> String {
        "Ошибка анализа: \(RussianCopy.operationError(error))"
    }

    func setLargeVideoBytes(_ bytes: Int64) {
        guard config.largeVideoBytes != bytes else { return }
        config.largeVideoBytes = bytes
        if !photos.isEmpty { refreshFindings() }
    }

    private func handle(_ p: AnalysisProgress, generation gen: Int) {
        guard gen == generation else { return }
        progress = (p.done, p.total)
        skipped = p.skipped
        if p.done - lastRecomputeAt >= Self.recomputeEvery {
            lastRecomputeAt = p.done
            refreshFindings()
        }
    }

    /// Пересчёт без ожидания; пока идёт предыдущий, новый откладывается до его конца (не копятся).
    private func refreshFindings() {
        guard !computing else {
            computeAgain = true
            return
        }
        computing = true
        Task {
            await computeFindings()
            computing = false
            if computeAgain {
                computeAgain = false
                refreshFindings()
            }
        }
    }

    /// Находки по индексу вне главного актора; применяется только самый поздний начатый пересчёт.
    private func computeFindings() async {
        guard let index else { return }
        computeSeq += 1
        let seq = computeSeq, gen = generation, photos = photos, config = config
        let result = await Task.detached(priority: .utility) {
            Result { try FindingsEngine.build(photos: photos, index: index, config: config) }
        }.value
        guard gen == generation, seq > appliedSeq else { return }
        appliedSeq = seq
        switch result {
        case .success(let groups): findings = groups
        case .failure(let error): lastError = Self.errorText(error)  // прежние находки остаются
        }
    }
}

/// Подборка к удалению, общая для всех групп находок; размер — по целым группам (Live Photo).
@MainActor @Observable
final class DeletionBasket {
    private var basket = PhotoBasket() { didSet { recount() } }
    private var catalog: [PhotoItem] = []
    private var findings: [FindingGroup] = []
    /// Виды, экраны которых человек открывал: их предложения отмечаются автоматически.
    private var shownKinds: Set<FindingKind> = []
    /// Ровно то, что удалится (с парами Live Photo), и его размер.
    private(set) var items: [PhotoItem] = []
    private(set) var bytes: Int64 = 0

    var keys: Set<PhotoKey> { basket.keys }

    func contains(_ key: PhotoKey) -> Bool { basket.keys.contains(key) }
    func toggle(_ key: PhotoKey) { basket.toggle(key) }
    func add(_ keys: some Sequence<PhotoKey>) { basket.add(keys) }
    func remove(_ keys: some Sequence<PhotoKey>) { basket.remove(keys) }
    func clear() { basket.clear() }
    func allMarked(_ group: FindingGroup) -> Bool { basket.allMarked(group) }

    /// Свежие находки: сверка автоматических отметок (устаревшие и ставшие «оставить» снимаются).
    func apply(findings: [FindingGroup]) {
        self.findings = findings
        basket.apply(findings, suggestFor: shownKinds)
    }

    /// Экран вида открыт: его предложения отмечаются (сейчас и при следующих пересчётах).
    func show(_ kind: FindingKind) {
        guard shownKinds.insert(kind).inserted else { return }
        basket.apply(findings, suggestFor: shownKinds)
    }

    /// Новый каталог (после загрузки или удаления): пропавшее из каталога уходит из подборки.
    func update(catalog: [PhotoItem]) {
        self.catalog = catalog
        basket.retain(present: Set(catalog.map(\.key)))  // didSet пересчитает items/bytes
    }

    /// Другой iPhone: подборка и память о предложениях — с нуля.
    func reset() {
        catalog = []
        findings = []
        shownKinds = []
        basket = PhotoBasket()
    }

    private func recount() {
        items = basket.items(in: catalog)
        bytes = items.reduce(0) { $0 + $1.key.size }
    }
}
