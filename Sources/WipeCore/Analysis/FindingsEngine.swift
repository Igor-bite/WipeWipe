import Foundation
import UniformTypeIdentifiers
import Vision

public enum FindingKind: String, Sendable, CaseIterable {
    case duplicates, similar, blurry, screenshots, utility, largeVideos
}

public struct FindingGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: FindingKind
    public let members: [PhotoKey]
    /// Для duplicates/similar — лучший кадр; иначе nil.
    public let keep: PhotoKey?
    /// Сумма размеров членов, кроме keep (для Live Photo — вместе с парным видео).
    public var suggestedDeleteBytes: Int64

    public init(id: String, kind: FindingKind, members: [PhotoKey], keep: PhotoKey?, suggestedDeleteBytes: Int64) {
        self.id = id
        self.kind = kind
        self.members = members
        self.keep = keep
        self.suggestedDeleteBytes = suggestedDeleteBytes
    }
}

public enum FindingsEngine {
    private static func isVideoUTI(_ uti: String) -> Bool {
        UTType(uti)?.conforms(to: .movie) ?? uti.hasPrefix("com.apple.quicktime")
    }

    /// Делит компоненту связности жадно по расстоянию до лучшего кадра (без цепочечного дрейфа):
    /// лучший по `score` (ничья — раньше созданный, затем имя) + все оставшиеся с distance ≤ threshold до него.
    /// Группа начинается с keep; возвращаются только группы ≥ 2.
    static func splitSimilar(
        _ component: [PhotoKey], score: (PhotoKey) -> Float, threshold: Float,
        distance: (PhotoKey, PhotoKey) -> Float?
    ) -> [[PhotoKey]] {
        var remaining = component.sorted {
            let l = score($0), r = score($1)
            if l != r { return l > r }
            return $0.created != $1.created ? $0.created < $1.created : $0.name < $1.name
        }
        var result: [[PhotoKey]] = []
        while let keep = remaining.first {
            remaining.removeFirst()
            var group = [keep]
            var rest: [PhotoKey] = []
            for m in remaining {
                if let d = distance(m, keep), d <= threshold { group.append(m) } else { rest.append(m) }
            }
            remaining = rest
            if group.count >= 2 { result.append(group) }
        }
        return result
    }

    private static func order(_ a: PhotoItem, _ b: PhotoItem) -> Bool {
        a.key.created != b.key.created ? a.key.created < b.key.created : a.key.name < b.key.name
    }

    public static func build(
        photos: [PhotoItem], analysis: [PhotoKey: PhotoAnalysis], config: AnalysisConfig
    ) -> [FindingGroup] {
        var videoByUTI: [String: Bool] = [:]
        func isVideo(_ p: PhotoItem) -> Bool {
            if let v = videoByUTI[p.uti] { return v }
            let v = isVideoUTI(p.uti)
            videoByUTI[p.uti] = v
            return v
        }
        // Видео-часть Live Photo никогда не попадает в находки сама.
        let visible = photos.filter { !($0.kind == .livePhoto && isVideo($0)) }.sorted(by: order)
        let byKey = Dictionary(visible.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })

        var groupBytes: [String: Int64] = [:]
        for p in photos { if let g = p.groupID { groupBytes[g, default: 0] += p.key.size } }

        func makeGroup(_ kind: FindingKind, members: [PhotoKey], keep: PhotoKey?) -> FindingGroup? {
            guard !members.isEmpty else { return nil }
            let keepGroup = keep.flatMap { byKey[$0]?.groupID }
            var seenGroups = Set<String>()
            var bytes: Int64 = 0
            for m in members where m != keep {
                if let g = byKey[m]?.groupID {
                    if g == keepGroup || !seenGroups.insert(g).inserted { continue }
                    bytes += groupBytes[g] ?? m.size
                } else {
                    bytes += m.size
                }
            }
            return FindingGroup(
                id: "\(kind.rawValue):\((keep ?? members[0]).description)", kind: kind, members: members, keep: keep,
                suggestedDeleteBytes: bytes)
        }

        var result: [[FindingGroup]] = []

        // Дубликаты.
        var dupBuckets: [String: [PhotoItem]] = [:]
        for p in visible where p.kind != .video && !isVideo(p) {
            guard let a = analysis[p.key] else { continue }
            dupBuckets["\(p.key.size)|\(a.dHash)|\(p.kind.rawValue)", default: []].append(p)
        }
        var inDuplicates = Set<PhotoKey>()
        var duplicates: [FindingGroup] = []
        for bucket in dupBuckets.values where bucket.count >= 2 {
            let members = bucket.sorted(by: order).map(\.key)  // первый — самый ранний
            inDuplicates.formUnion(members)
            if let g = makeGroup(.duplicates, members: members, keep: members[0]) { duplicates.append(g) }
        }
        result.append(duplicates)

        // Похожие: featureprint декодируется один раз на фото.
        var prints: [PhotoKey: VNFeaturePrintObservation] = [:]
        let stills = visible.filter { $0.kind != .video && !isVideo($0) && !inDuplicates.contains($0.key) }
        for p in stills {
            if let a = analysis[p.key], let obs = try? ImagePrimitives.decodeFeaturePrint(a.featurePrint) {
                prints[p.key] = obs
            }
        }
        let candidates = stills.filter { prints[$0.key] != nil }.map { (key: $0.key, date: $0.key.created) }
        let components = SimilarGrouper.groups(
            candidates, window: config.similarTimeWindow, threshold: config.similarDistance
        ) { a, b in
            guard let x = prints[a], let y = prints[b] else { return nil }
            return try? ImagePrimitives.distance(x, y)
        }
        var similar: [FindingGroup] = []
        for component in components {
            let parts = splitSimilar(
                component, score: { analysis[$0]?.overallScore ?? 0 }, threshold: config.similarDistance
            ) { a, b in
                guard let x = prints[a], let y = prints[b] else { return nil }
                return try? ImagePrimitives.distance(x, y)
            }
            for part in parts {
                let members = part.sorted {
                    $0.created != $1.created ? $0.created < $1.created : $0.name < $1.name
                }
                if let g = makeGroup(.similar, members: members, keep: part[0]) { similar.append(g) }
            }
        }
        result.append(similar)

        // Размытые.
        let blurry = visible.filter { p in
            guard p.kind != .video, !isVideo(p), !ScreenshotDetector.isScreenshot(p),
                let a = analysis[p.key], !a.isUtility, min(p.pixelWidth, p.pixelHeight) >= 64,
                a.blurVariance > 0, a.blurVariance < config.blurVarianceThreshold
            else { return false }
            return true
        }
        result.append([makeGroup(.blurry, members: blurry.map(\.key), keep: nil)].compactMap { $0 })

        // Скриншоты.
        let shots = visible.filter(ScreenshotDetector.isScreenshot)
        result.append([makeGroup(.screenshots, members: shots.map(\.key), keep: nil)].compactMap { $0 })

        // Служебные.
        let utility = visible.filter {
            $0.kind != .video && !isVideo($0) && analysis[$0.key]?.isUtility == true
                && !ScreenshotDetector.isScreenshot($0)
        }
        result.append([makeGroup(.utility, members: utility.map(\.key), keep: nil)].compactMap { $0 })

        // Большие видео.
        let videos = visible.filter { $0.kind == .video && $0.key.size >= config.largeVideoBytes }
            .sorted { $0.key.size != $1.key.size ? $0.key.size > $1.key.size : order($0, $1) }
        result.append([makeGroup(.largeVideos, members: videos.map(\.key), keep: nil)].compactMap { $0 })

        return result.flatMap { groups in
            groups.sorted {
                $0.suggestedDeleteBytes != $1.suggestedDeleteBytes
                    ? $0.suggestedDeleteBytes > $1.suggestedDeleteBytes : $0.id < $1.id
            }
        }
    }
}
