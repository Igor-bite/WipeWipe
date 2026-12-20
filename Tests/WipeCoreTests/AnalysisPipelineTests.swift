import Foundation
import Synchronization
import Testing

@testable import WipeCore

struct AnalysisPipelineTests {
    private static func photos(_ names: [String]) -> [PhotoItem] {
        names.enumerated().map { i, name in
            PhotoItem.fixture(name: name, size: Int64(1_000 + i), created: Scenario.t0 + Double(i) * 1_000)
        }
    }

    private static func pipeline(_ index: IndexStore, _ fake: FakeAnalyzer) -> AnalysisPipeline {
        AnalysisPipeline(index: index, imageFor: fake.image(for:), analyze: fake.analyze)
    }

    @Test func analyzesMissingAndStoresInIndex() async throws {
        let index = try IndexStore.inMemory()
        let fake = FakeAnalyzer()
        let items = Self.photos(["a", "b", "c"])
        let result = try await Self.pipeline(index, fake).run(items)
        #expect(result == AnalysisRunResult(analyzed: 3, skipped: 0, total: 3))
        #expect(try index.missing(items.map(\.key)).isEmpty)
        #expect(Set(fake.imageCalls) == ["a", "b", "c"])
    }

    @Test func secondRunAnalyzesNothing() async throws {
        let index = try IndexStore.inMemory()
        let items = Self.photos(["a", "b", "c"])
        _ = try await Self.pipeline(index, FakeAnalyzer()).run(items)
        let again = FakeAnalyzer()
        let result = try await Self.pipeline(index, again).run(items)
        #expect(result == AnalysisRunResult(analyzed: 0, skipped: 0, total: 0))
        #expect(again.imageCalls.isEmpty)
    }

    @Test func onlyNewPhotosAreAnalyzedOnRerun() async throws {
        let index = try IndexStore.inMemory()
        let items = Self.photos(["a", "b", "c"])
        _ = try await Self.pipeline(index, FakeAnalyzer()).run(Array(items.prefix(2)))
        let again = FakeAnalyzer()
        let result = try await Self.pipeline(index, again).run(items)
        #expect(result.analyzed == 1)
        #expect(again.imageCalls == ["c"])
    }

    @Test func videosAndLivePhotoVideoPartsAreSkipped() async throws {
        let index = try IndexStore.inMemory()
        let fake = FakeAnalyzer()
        let items: [PhotoItem] = [
            .fixture(name: "still.HEIC"),
            .fixture(name: "clip.MOV", uti: "com.apple.quicktime-movie", durationSeconds: 3, kind: .video),
            .fixture(name: "live.HEIC", group: "g", kind: .livePhoto),
            .fixture(name: "live.MOV", uti: "com.apple.quicktime-movie", group: "g", kind: .livePhoto),
        ]
        let result = try await Self.pipeline(index, fake).run(items)
        #expect(result.total == 2)
        #expect(Set(fake.imageCalls) == ["still.HEIC", "live.HEIC"])
        #expect(AnalysisPipeline.needsAnalysis(items).map(\.key.name) == ["still.HEIC", "live.HEIC"])
    }

    @Test func failuresAreSkippedNotRetriedAndDoNotAbort() async throws {
        let index = try IndexStore.inMemory()
        let fake = FakeAnalyzer(failImage: ["b"], failAnalyze: ["d"])
        let items = Self.photos(["a", "b", "c", "d", "e"])
        let seen = Mutex<[AnalysisProgress]>([])
        let result = try await Self.pipeline(index, fake).run(items) { p in seen.withLock { $0.append(p) } }
        #expect(result == AnalysisRunResult(analyzed: 3, skipped: 2, total: 5))
        #expect(fake.imageCalls.count == 5)
        #expect(try index.missing(items.map(\.key)).map(\.name) == ["b", "d"])
        #expect(seen.withLock { $0.last } == AnalysisProgress(done: 5, total: 5, skipped: 2))
    }

    @Test func progressStartsAtZeroAndGrowsByOne() async throws {
        let index = try IndexStore.inMemory()
        let seen = Mutex<[AnalysisProgress]>([])
        _ = try await Self.pipeline(index, FakeAnalyzer()).run(Self.photos(["a", "b", "c"])) { p in
            seen.withLock { $0.append(p) }
        }
        #expect(seen.withLock { $0.map(\.done) } == [0, 1, 2, 3])
        #expect(seen.withLock { $0.allSatisfy { $0.total == 3 } })
    }

    @Test func neverMoreThanFourAtOnce() async throws {
        let index = try IndexStore.inMemory()
        let fake = FakeAnalyzer(delay: .milliseconds(20))
        let items = Self.photos((0..<20).map { "p\($0)" })
        let result = try await Self.pipeline(index, fake).run(items)
        #expect(result.analyzed == 20)
        #expect(fake.peak == AnalysisPipeline.defaultConcurrency)
        #expect(AnalysisPipeline.defaultConcurrency == 4)
    }

    @Test func cancellationStopsAndKeepsFinishedResults() async throws {
        let index = try IndexStore.inMemory()
        let fake = FakeAnalyzer(fastCalls: 2)
        let items = Self.photos((0..<10).map { "p\($0)" })
        let (reached, signal) = AsyncStream<Void>.makeStream()
        let pipeline = Self.pipeline(index, fake)
        let task = Task {
            try await pipeline.run(items) { p in if p.done == 2 { signal.yield(()) } }
        }
        for await _ in reached { break }
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(try index.missing(items.map(\.key)).count == 8)
        // Повторный запуск анализирует только оставшиеся.
        let again = FakeAnalyzer()
        #expect(try await Self.pipeline(index, again).run(items).analyzed == 8)
    }

    @Test func findingsUseIndexedAnalysis() async throws {
        let index = try IndexStore.inMemory()
        // Одинаковый размер и dHash (fake кодирует dHash высотой изображения) → дубли.
        let items = [
            PhotoItem.fixture(name: "a", size: 5_000, created: Scenario.t0),
            PhotoItem.fixture(name: "b", size: 5_000, created: Scenario.t0 + 5_000),
        ]
        #expect(try FindingsEngine.build(photos: items, index: index, config: .default).isEmpty)
        _ = try await Self.pipeline(index, FakeAnalyzer()).run(items)
        let groups = try FindingsEngine.build(photos: items, index: index, config: .default)
        #expect(groups.map(\.kind) == [.duplicates])
        #expect(groups.first?.members == items.map(\.key))
    }
}
