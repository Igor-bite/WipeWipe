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
    private(set) var findings: [FindingGroup] = []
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
            // Отмена (или сбой чтения индекса): уже записанное остаётся; состояние сбрасывает тот, кто отменил.
            guard gen == generation else { return }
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
        phase = .idle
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
        let groups = await Task.detached(priority: .utility) {
            try? FindingsEngine.build(photos: photos, index: index, config: config)
        }.value
        guard let groups, gen == generation, seq > appliedSeq else { return }
        appliedSeq = seq
        findings = groups
    }
}

/// Подборка к удалению, общая для всех групп находок; размер — по целым группам (Live Photo).
@MainActor @Observable
final class DeletionBasket {
    private var basket = PhotoBasket() { didSet { recount() } }
    private var catalog: [PhotoItem] = []
    /// Ровно то, что удалится (с парами Live Photo), и его размер.
    private(set) var items: [PhotoItem] = []
    private(set) var bytes: Int64 = 0

    var keys: Set<PhotoKey> { basket.keys }

    func contains(_ key: PhotoKey) -> Bool { basket.keys.contains(key) }
    func toggle(_ key: PhotoKey) { basket.toggle(key) }
    func add(_ keys: some Sequence<PhotoKey>) { basket.add(keys) }
    func remove(_ keys: some Sequence<PhotoKey>) { basket.remove(keys) }
    func clear() { basket.clear() }
    func suggest(_ groups: [FindingGroup]) { basket.suggest(groups) }

    /// Новый каталог (после загрузки или удаления): пропавшее из каталога уходит из подборки.
    func update(catalog: [PhotoItem]) {
        self.catalog = catalog
        basket.retain(present: Set(catalog.map(\.key)))  // didSet пересчитает items/bytes
    }

    /// Другой iPhone: подборка и память о предложениях — с нуля.
    func reset() {
        catalog = []
        basket = PhotoBasket()
    }

    private func recount() {
        items = basket.items(in: catalog)
        bytes = items.reduce(0) { $0 + $1.key.size }
    }
}
