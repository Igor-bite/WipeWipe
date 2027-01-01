import CoreGraphics
import Foundation
import Observation
import WipeCore

/// Сверка фото iPhone с папками на диске: обход папок → точные совпадения → (по желанию) внешне похожие.
/// Новый запуск отменяет прежний; ничего не скачивает и не меняет.
@MainActor @Observable
final class CompareRunner {
    enum Phase: Equatable {
        case idle
        case scanning(files: Int)
        case comparing(done: Int, total: Int)
        case visual(done: Int, total: Int)
        case finished
        case failed(String)
        /// Есть недоступные папки: без согласия человека сверка не идёт, иначе имеющееся выглядело бы новым.
        case foldersUnavailable([String])
    }

    struct Job {
        let photos: [PhotoItem]
        let folders: [URL]
        let visual: Bool
        let store: IndexStore?
        let read: ExportMatcher.PhoneRead
        let thumbnail: VisualMatcher.Thumbnail
    }

    private(set) var phase: Phase = .idle
    /// Что осталось несверенным в последнем прогоне; nil — всё сверено.
    private(set) var note: String?
    /// Пусто, пока нет результата.
    @ObservationIgnored private(set) var statuses: [PhotoKey: ExportStatus] = [:]
    /// `suggest` — сверка закончена: можно предложить новые.
    @ObservationIgnored var onStatuses: ((_ statuses: [PhotoKey: ExportStatus], _ suggest: Bool) -> Void)?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var units: [PhotoUnit] = []
    @ObservationIgnored private var exact: [PhotoKey: URL] = [:]
    @ObservationIgnored private var similar: [PhotoKey: URL] = [:]

    var isRunning: Bool {
        switch phase {
        case .scanning, .comparing, .visual: true
        case .idle, .finished, .failed, .foldersUnavailable: false
        }
    }

    func start(_ job: Job) {
        reset()
        units = photoUnits(job.photos)
        phase = .scanning(files: 0)
        let gen = generation
        task = Task { await run(job, gen) }
    }

    /// Останавливает сверку и забывает результат.
    func reset() {
        task?.cancel()
        task = nil
        generation += 1
        phase = .idle
        note = nil
        (exact, similar) = ([:], [:])
        if !statuses.isEmpty {
            statuses = [:]
            onStatuses?([:], true)
        }
    }

    func foldersUnavailable(_ reasons: [String]) {
        reset()
        phase = .foldersUnavailable(reasons)
    }

    /// Только что скачанное уже есть на диске — без новой сверки.
    func markDownloaded(_ copies: [PhotoKey: URL]) {
        guard phase == .finished, !copies.isEmpty else { return }
        exact.merge(copies) { _, new in new }
        publish(suggest: true)
    }

    private func publish(suggest: Bool) {
        statuses = exportStatuses(units: units, exact: exact, visual: similar)
        onStatuses?(statuses, suggest)
    }

    private func run(_ job: Job, _ gen: Int) async {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Сверка фото с диском")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let sizes = Set(job.photos.map(\.key.size))
            let index = try await Self.scan(job.folders, sizes: sizes, images: job.visual) { [weak self] files in
                Task { @MainActor in self?.show(.scanning(files: files), gen) }
            }
            let matcher = ExportMatcher(read: job.read)
            let found = try await matcher.match(job.photos, index: index, folders: job.folders) { [weak self] done, total in
                await self?.show(.comparing(done: done, total: total), gen)
            }
            guard gen == generation else { return }
            exact = found.byKey
            if job.visual {
                publish(suggest: false)
                let alike = try await VisualMatcher(store: job.store, thumbnail: job.thumbnail).match(
                    visualCandidates(units: units, exact: exact), images: index.images, folders: job.folders
                ) { [weak self] done, total in
                    await self?.show(.visual(done: done, total: total), gen)
                }
                guard gen == generation else { return }
                similar = alike
            }
            var notes: [String] = []
            if found.unverified > 0 { notes.append("не удалось сверить \(found.unverified) — они среди новых") }
            if index.unreadable > 0 { notes.append("на диске не прочитано: \(index.unreadable)") }
            note = notes.isEmpty ? nil : notes.joined(separator: "; ")
            phase = .finished
            publish(suggest: true)
        } catch {
            guard gen == generation else { return }
            reset()
            if !(error is CancellationError) { phase = .failed(RussianCopy.operationError(error)) }
        }
    }

    /// Опоздавшие сообщения прежнего прогона и прежнего шага отбрасываются.
    private func show(_ next: Phase, _ gen: Int) {
        guard gen == generation, isRunning else { return }
        if case .scanning = next { guard case .scanning = phase else { return } }
        phase = next
    }

    private static func scan(
        _ folders: [URL], sizes: Set<Int64>, images: Bool, onProgress: @escaping @Sendable (Int) -> Void
    ) async throws -> DiskIndex {
        try await blockingIO { check in
            try DiskIndex.build(
                folders: folders, sizes: sizes, includeImages: images, checkCancellation: check, onProgress: onProgress)
        }
    }
}
