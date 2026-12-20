import CoreGraphics
import Foundation

/// Ход прогона анализа: `done` — обработано (проанализировано + пропущено) из `total`.
public struct AnalysisProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int
    /// Сколько фото не удалось проанализировать (нет изображения, сбой Vision, сбой записи).
    public var skipped: Int

    public init(done: Int, total: Int, skipped: Int = 0) {
        self.done = done
        self.total = total
        self.skipped = skipped
    }
}

public struct AnalysisRunResult: Sendable, Equatable {
    public var analyzed: Int
    public var skipped: Int
    /// Сколько фото требовало анализа в этом прогоне.
    public var total: Int

    public init(analyzed: Int, skipped: Int, total: Int) {
        self.analyzed = analyzed
        self.skipped = skipped
        self.total = total
    }
}

/// Инкрементальный анализ фото в `IndexStore`: только стоп-кадры без актуальной записи, не больше
/// `concurrency` фото одновременно. Сбой на фото — пропуск (без повтора в этом прогоне, прогон идёт дальше).
/// Отмена: новые фото не начинаются, `run` бросает `CancellationError`; уже записанное остаётся в индексе.
public struct AnalysisPipeline: Sendable {
    public static let defaultConcurrency = 4
    public typealias ImageProvider = @Sendable (PhotoItem) async throws -> CGImage
    public typealias Analyzer = @Sendable (CGImage) async throws -> PhotoAnalysis

    private let index: IndexStore
    private let concurrency: Int
    private let imageFor: ImageProvider
    private let analyze: Analyzer

    public init(
        index: IndexStore, concurrency: Int = AnalysisPipeline.defaultConcurrency,
        imageFor: @escaping ImageProvider,
        analyze: @escaping Analyzer = { try await ImagePrimitives.analyze($0) }
    ) {
        self.index = index
        self.concurrency = max(1, concurrency)
        self.imageFor = imageFor
        self.analyze = analyze
    }

    /// Фото, которым нужен анализ: без видео и без видео-частей Live Photo. Порядок сохраняется.
    public static func needsAnalysis(_ photos: [PhotoItem]) -> [PhotoItem] {
        var videoByUTI: [String: Bool] = [:]
        return photos.filter { p in
            guard p.kind != .video else { return false }
            if let v = videoByUTI[p.uti] { return !v }
            let v = FindingsEngine.isVideoUTI(p.uti)
            videoByUTI[p.uti] = v
            return !v
        }
    }

    /// Что проанализирует следующий `run`: стоп-кадры без актуальной записи в индексе, без повторов.
    public func pending(_ photos: [PhotoItem]) throws -> [PhotoItem] {
        let stills = Self.needsAnalysis(photos)
        let missing = Set(try index.missing(stills.map(\.key)))
        var seen = Set<PhotoKey>()
        return stills.filter { missing.contains($0.key) && seen.insert($0.key).inserted }
    }

    /// `progress` вызывается последовательно: сначала (0, total), затем после каждого обработанного фото.
    public func run(
        _ photos: [PhotoItem], progress: @escaping @Sendable (AnalysisProgress) async -> Void = { _ in }
    ) async throws -> AnalysisRunResult {
        let todo = try pending(photos)
        var state = AnalysisProgress(done: 0, total: todo.count)
        await progress(state)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            var queue = todo.makeIterator()
            for _ in 0..<concurrency {
                guard let item = queue.next() else { break }
                group.addTask { try await self.analyzeOne(item) }
            }
            while let analyzed = try await group.next() {
                state.done += 1
                if !analyzed { state.skipped += 1 }
                await progress(state)
                try Task.checkCancellation()
                if let item = queue.next() {
                    group.addTask { try await self.analyzeOne(item) }
                }
            }
        }
        return AnalysisRunResult(analyzed: state.done - state.skipped, skipped: state.skipped, total: state.total)
    }

    /// true — записано в индекс; false — пропущено из-за сбоя. Отмена пробрасывается.
    private func analyzeOne(_ item: PhotoItem) async throws -> Bool {
        do {
            let image = try await imageFor(item)
            try Task.checkCancellation()
            try index.put(item.key, try await analyze(image))
            return true
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return false
        }
    }
}

extension FindingsEngine {
    /// Находки по уже записанному в индексе анализу: непроанализированные фото участвуют только в видах,
    /// которым анализ не нужен (скриншоты, большие видео).
    public static func build(photos: [PhotoItem], index: IndexStore, config: AnalysisConfig) throws -> [FindingGroup] {
        let analysis = try index.analyses(for: AnalysisPipeline.needsAnalysis(photos).map(\.key))
        return build(photos: photos, analysis: analysis, config: config)
    }
}
