import Foundation
import Testing

@testable import WipeCore

struct FindingsTests {
    private func build(_ photos: [PhotoItem], _ analysis: [PhotoKey: PhotoAnalysis] = [:]) -> [FindingGroup] {
        FindingsEngine.build(photos: photos, analysis: analysis, config: .default)
    }

    @Test func screenshotDetection() {
        #expect(ScreenshotDetector.isScreenshot(.fixture(name: "IMG_1.PNG", uti: "public.png", pixelWidth: 1179, pixelHeight: 2556)))
        #expect(ScreenshotDetector.isScreenshot(.fixture(name: "IMG_1.PNG", uti: "public.png", pixelWidth: 2556, pixelHeight: 1179)))
        #expect(!ScreenshotDetector.isScreenshot(.fixture(name: "IMG_1.HEIC", uti: "public.heic", pixelWidth: 1179, pixelHeight: 2556)))
        #expect(!ScreenshotDetector.isScreenshot(.fixture(name: "IMG_1.PNG", uti: "public.png", pixelWidth: 1000, pixelHeight: 2000)))
    }

    @Test func similarGroupsWithinWindowOnly() {
        let t0 = Date(timeIntervalSince1970: 0)
        let items = [("a", 0.0), ("b", 10.0), ("c", 1000.0)].map { (key: PhotoKey.fixture($0.0), date: t0 + $0.1) }
        let g = SimilarGrouper.groups(items, window: 120, threshold: 0.5) { _, _ in 0.1 }
        #expect(g.map { Set($0.map(\.name)) } == [["a", "b"]])
    }

    @Test func similarGrouperRespectsThresholdAndUnknownDistance() {
        let t0 = Date(timeIntervalSince1970: 0)
        let items = ["a", "b", "c", "d"].enumerated().map { (key: PhotoKey.fixture($1), date: t0 + Double($0)) }
        let g = SimilarGrouper.groups(items, window: 120, threshold: 0.5) { x, y in
            if Set([x.name, y.name]) == ["a", "b"] { return 0.5 }  // ровно порог — связано
            if Set([x.name, y.name]) == ["b", "c"] { return 0.6 }  // выше порога
            if Set([x.name, y.name]) == ["c", "d"] { return nil }  // неизвестно
            return 0.9
        }
        #expect(g.map { $0.map(\.name) } == [["a", "b"]])
    }

    @Test func similarGrouperChainsAndSortsMembers() {
        let t0 = Date(timeIntervalSince1970: 0)
        // a-b и b-c близки, a-c нет → одна группа по цепочке; вход не по порядку дат.
        let items = [("c", 100.0), ("a", 0.0), ("b", 50.0)].map { (key: PhotoKey.fixture($0.0), date: t0 + $0.1) }
        let g = SimilarGrouper.groups(items, window: 60, threshold: 0.5) { x, y in
            Set([x.name, y.name]) == ["a", "c"] ? 0.9 : 0.1
        }
        #expect(g.map { $0.map(\.name) } == [["a", "b", "c"]])
    }

    @Test func similarGrouperScales() {
        let t0 = Date(timeIntervalSince1970: 0)
        let items = (0..<20_000).map { (key: PhotoKey.fixture("\($0)"), date: t0 + Double($0) * 600) }
        let start = ContinuousClock.now
        _ = SimilarGrouper.groups(items, window: 120, threshold: 0.5) { _, _ in 1 }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func findingsKeepBestInSimilar() {
        let (photos, analysis) = Scenario.similarPair(scores: ["a": 0.2, "b": 0.8])
        let g = FindingsEngine.build(photos: photos, analysis: analysis, config: .default).first { $0.kind == .similar }
        #expect(g?.keep?.name == "b")
        #expect(g?.suggestedDeleteBytes == photos.first { $0.key.name == "a" }!.key.size)
    }

    @Test func similarTieKeepsEarliest() {
        let (photos, analysis) = Scenario.similarPair(scores: ["a": 0.5, "b": 0.5])
        let g = build(photos, analysis).first { $0.kind == .similar }
        #expect(g?.keep?.name == "a")
    }

    @Test func undecodableFeaturePrintMeansNoSimilarity() {
        var (photos, analysis) = Scenario.similarPair(scores: [:])
        analysis[photos[0].key] = .fixture(dHash: 1, featurePrint: Data([1, 2, 3]))
        #expect(!build(photos, analysis).contains { $0.kind == .similar })
    }

    @Test func findingsDuplicatesExcludedFromSimilar() {
        let (photos, analysis) = Scenario.exactDuplicates()
        let groups = FindingsEngine.build(photos: photos, analysis: analysis, config: .default)
        #expect(groups.contains { $0.kind == .duplicates })
        #expect(!groups.contains { $0.kind == .similar })
    }

    @Test func duplicatesKeepEarliestTieBreaksByName() {
        let a = PhotoItem.fixture(name: "b", size: 500)
        let b = PhotoItem.fixture(name: "a", size: 500)
        let c = PhotoItem.fixture(name: "c", size: 500, created: Scenario.t0 + 9)
        let analysis = Dictionary(uniqueKeysWithValues: [a, b, c].map { ($0.key, PhotoAnalysis.fixture(dHash: 5)) })
        let g = build([a, b, c], analysis).first { $0.kind == .duplicates }
        #expect(g?.keep?.name == "a")
        #expect(g?.suggestedDeleteBytes == 1_000)
        #expect(g?.members.count == 3)
    }

    @Test func duplicatesRequireSameSizeAndKind() {
        let a = PhotoItem.fixture(name: "a", size: 500)
        let b = PhotoItem.fixture(name: "b", size: 501)
        let analysis = [a.key: PhotoAnalysis.fixture(dHash: 5), b.key: .fixture(dHash: 5)]
        #expect(!build([a, b], analysis).contains { $0.kind == .duplicates })
    }

    @Test func blurryRules() {
        let blurry = PhotoItem.fixture(name: "blur")
        let sharp = PhotoItem.fixture(name: "sharp")
        let zero = PhotoItem.fixture(name: "zero")
        let tiny = PhotoItem.fixture(name: "tiny", pixelWidth: 60, pixelHeight: 3000)
        let noAnalysis = PhotoItem.fixture(name: "none")
        let video = PhotoItem.fixture(name: "v.MOV", uti: "com.apple.quicktime-movie", kind: .video)
        let shot = PhotoItem.fixture(name: "s.PNG", uti: "public.png", pixelWidth: 1179, pixelHeight: 2556)
        let analysis: [PhotoKey: PhotoAnalysis] = [
            blurry.key: .fixture(dHash: 1, blurVariance: 10), sharp.key: .fixture(dHash: 2, blurVariance: 500),
            zero.key: .fixture(dHash: 3, blurVariance: 0), tiny.key: .fixture(dHash: 4, blurVariance: 10),
            video.key: .fixture(dHash: 5, blurVariance: 10), shot.key: .fixture(dHash: 6, blurVariance: 10),
        ]
        let groups = build([blurry, sharp, zero, tiny, noAnalysis, video, shot], analysis)
        #expect(groups.first { $0.kind == .blurry }?.members == [blurry.key])
        #expect(groups.first { $0.kind == .screenshots }?.members == [shot.key])
    }

    @Test func utilityExcludesScreenshots() {
        let u = PhotoItem.fixture(name: "u")
        let shot = PhotoItem.fixture(name: "s.PNG", uti: "public.png", pixelWidth: 1179, pixelHeight: 2556)
        let analysis = [u.key: PhotoAnalysis.fixture(dHash: 1, isUtility: true), shot.key: .fixture(dHash: 2, isUtility: true)]
        let groups = build([u, shot], analysis)
        #expect(groups.first { $0.kind == .utility }?.members == [u.key])
    }

    @Test func largeVideosThreshold() {
        let v = PhotoItem.fixture(name: "V.MOV", size: 300_000_000, uti: "com.apple.quicktime-movie", kind: .video)
        let groups = FindingsEngine.build(photos: [v], analysis: [:], config: .default)
        #expect(groups.first { $0.kind == .largeVideos }?.members == [v.key])
    }

    @Test func largeVideosSortedAndFiltered() {
        let big = PhotoItem.fixture(name: "big.MOV", size: 900_000_000, uti: "com.apple.quicktime-movie", kind: .video)
        let mid = PhotoItem.fixture(name: "mid.MOV", size: 200_000_000, uti: "com.apple.quicktime-movie", kind: .video)
        let small = PhotoItem.fixture(name: "small.MOV", size: 199_999_999, uti: "com.apple.quicktime-movie", kind: .video)
        let live = PhotoItem.fixture(
            name: "live.MOV", size: 400_000_000, uti: "com.apple.quicktime-movie", group: "G", kind: .livePhoto)
        let g = build([mid, small, big, live]).first { $0.kind == .largeVideos }
        #expect(g?.members == [big.key, mid.key])
        #expect(g?.keep == nil)
        #expect(g?.suggestedDeleteBytes == 1_100_000_000)
    }

    @Test func livePhotoVideoCountsInDeleteBytesButNeverAppears() {
        let stillA = PhotoItem.fixture(name: "a.HEIC", size: 1_000, group: "GA", kind: .livePhoto)
        let movA = PhotoItem.fixture(
            name: "a.MOV", size: 5_000, uti: "com.apple.quicktime-movie", group: "GA", kind: .livePhoto)
        let stillB = PhotoItem.fixture(name: "b.HEIC", size: 2_000, created: Scenario.t0 + 10, group: "GB", kind: .livePhoto)
        let movB = PhotoItem.fixture(
            name: "b.MOV", size: 7_000, created: Scenario.t0 + 10, uti: "com.apple.quicktime-movie", group: "GB",
            kind: .livePhoto)
        let analysis: [PhotoKey: PhotoAnalysis] = [
            stillA.key: .fixture(dHash: 1, featurePrint: Scenario.sharedPrint, overallScore: 0.1),
            stillB.key: .fixture(dHash: 2, featurePrint: Scenario.sharedPrint, overallScore: 0.9),
            movA.key: .fixture(dHash: 1, featurePrint: Scenario.sharedPrint, blurVariance: 1),
            movB.key: .fixture(dHash: 2, featurePrint: Scenario.sharedPrint, blurVariance: 1),
        ]
        let groups = build([stillA, movA, stillB, movB], analysis)
        let similar = groups.first { $0.kind == .similar }
        #expect(similar?.keep == stillB.key)
        #expect(similar?.members == [stillA.key, stillB.key])
        #expect(similar?.suggestedDeleteBytes == 6_000)
        let moviesKeys: Set<PhotoKey> = [movA.key, movB.key]
        #expect(groups.allSatisfy { $0.members.allSatisfy { !moviesKeys.contains($0) } })
    }

    @Test func orderingAndStableIDs() {
        let shotSmall = PhotoItem.fixture(name: "s1.PNG", size: 10, uti: "public.png", pixelWidth: 1179, pixelHeight: 2556)
        let shot = PhotoItem.fixture(name: "s2.PNG", size: 20, uti: "public.png", pixelWidth: 1179, pixelHeight: 2556)
        let v = PhotoItem.fixture(name: "V.MOV", size: 300_000_000, uti: "com.apple.quicktime-movie", kind: .video)
        let (dups, dupAnalysis) = Scenario.exactDuplicates()
        var analysis = dupAnalysis
        analysis[shotSmall.key] = .fixture(dHash: 100)
        analysis[shot.key] = .fixture(dHash: 101)
        let all = [v, shot, shotSmall] + dups
        let first: [FindingGroup] = build(all, analysis)
        #expect(first.map(\.kind) == [FindingKind.duplicates, .screenshots, .largeVideos])
        #expect(first.first?.id == "duplicates:\(dups[0].key.description)")
        let again: [FindingGroup] = build(all.reversed(), analysis)
        #expect(first.map(\.id) == again.map(\.id))
    }

    // MARK: similar splitting (R24)

    private func splitKeys(_ names: [String], scores: [String: Float], near: Set<Set<String>>) -> [[String]] {
        let keys = names.map { PhotoKey.fixture($0) }
        let groups = FindingsEngine.splitSimilar(
            keys, score: { scores[$0.name] ?? 0 }, threshold: 0.5
        ) { a, b in near.contains([a.name, b.name]) ? 0.1 : 0.9 }
        return groups.map { $0.map(\.name) }
    }

    @Test func driftingChainIsSplitByDistanceToKeep() {
        // a~b, b~c, c~d, но a≁c, a≁d; лучший — a.
        let g = splitKeys(
            ["a", "b", "c", "d"], scores: ["a": 0.9, "b": 0.5, "c": 0.4, "d": 0.3],
            near: [["a", "b"], ["b", "c"], ["c", "d"]])
        #expect(g == [["a", "b"], ["c", "d"]])
    }

    @Test func tightClusterStaysOneGroup() {
        let g = splitKeys(
            ["a", "b", "c"], scores: ["b": 0.9], near: [["a", "b"], ["b", "c"], ["a", "c"]])
        #expect(g == [["b", "a", "c"]])
    }

    @Test func splitIsStableForReversedInput() {
        let near: Set<Set<String>> = [["a", "b"], ["b", "c"], ["c", "d"]]
        let scores: [String: Float] = ["a": 0.9, "b": 0.5, "c": 0.4, "d": 0.3]
        #expect(
            splitKeys(["a", "b", "c", "d"], scores: scores, near: near)
                == splitKeys(["d", "c", "b", "a"], scores: scores, near: near))
    }

    @Test func driftingBurstEndToEnd() {
        // Реальные featureprint'ы идентичны → один кластер; проверяем, что engine даёт одну группу с keep.
        let (photos, analysis) = Scenario.similarPair(scores: ["a": 0.2, "b": 0.8])
        let g = build(photos, analysis).filter { $0.kind == .similar }
        #expect(g.count == 1)
    }

    // MARK: folded minors

    @Test func duplicatesExcludeVideos() {
        let a = PhotoItem.fixture(name: "a.MOV", size: 500, uti: "com.apple.quicktime-movie", kind: .video)
        let b = PhotoItem.fixture(name: "b.MOV", size: 500, uti: "com.apple.quicktime-movie", kind: .video)
        let analysis = [a.key: PhotoAnalysis.fixture(dHash: 5), b.key: .fixture(dHash: 5)]
        #expect(!build([a, b], analysis).contains { $0.kind == .duplicates })
    }

    @Test func blurryExcludesUtility() {
        let u = PhotoItem.fixture(name: "u")
        let analysis = [u.key: PhotoAnalysis.fixture(dHash: 1, blurVariance: 10, isUtility: true)]
        #expect(!build([u], analysis).contains { $0.kind == .blurry })
    }

    @Test func utilityExcludesVideos() {
        let v = PhotoItem.fixture(name: "v.MOV", uti: "com.apple.quicktime-movie", kind: .video)
        let lv = PhotoItem.fixture(name: "l.MOV", uti: "com.apple.quicktime-movie", group: "G", kind: .livePhoto)
        let analysis = [v.key: PhotoAnalysis.fixture(dHash: 1, isUtility: true), lv.key: .fixture(dHash: 2, isUtility: true)]
        #expect(!build([v, lv], analysis).contains { $0.kind == .utility })
    }

    @Test func screenshotDetectionCoversEveryTableEntry() {
        #expect(ScreenshotDetector.iPhoneScreenPixels.count == 13)
        for size in ScreenshotDetector.iPhoneScreenPixels {
            let (w, h) = (size[0], size[1])
            #expect(ScreenshotDetector.isScreenshot(.fixture(uti: "public.png", pixelWidth: w, pixelHeight: h)))
            #expect(ScreenshotDetector.isScreenshot(.fixture(uti: "public.png", pixelWidth: h, pixelHeight: w)))
        }
    }
}
