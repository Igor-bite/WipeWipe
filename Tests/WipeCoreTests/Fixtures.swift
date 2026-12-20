import Foundation
import WipeCore

extension PhotoItem {
    /// Единственный фикстурный конструктор `PhotoItem` для тестов; все параметры со значениями по умолчанию.
    static func fixture(
        name: String = "IMG_0001.HEIC",
        size: Int64 = 1_000,
        created: Date = Date(timeIntervalSince1970: 1_700_000_000),
        dcimPath: String? = nil,
        uti: String = "public.heic",
        pixelWidth: Int = 4032,
        pixelHeight: Int = 3024,
        durationSeconds: Double? = nil,
        group: String? = nil,
        kind: PhotoKind = .photo
    ) -> PhotoItem {
        PhotoItem(
            key: PhotoKey(name: name, size: size, created: created),
            dcimPath: dcimPath, uti: uti, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            durationSeconds: durationSeconds, groupID: group, kind: kind)
    }
}

extension JournalEntry {
    /// Единственный фикстурный конструктор `JournalEntry` для тестов; все параметры со значениями по умолчанию.
    static func fixture(
        id: Int64? = nil,
        kind: ItemKind = .photo,
        identifier: String = "IMG_0001.HEIC",
        name: String = "IMG_0001.HEIC",
        bytes: Int64 = 1_000,
        date: Date = Date(timeIntervalSince1970: 1_700_000_000),
        copyPath: String? = nil,
        sha256: String? = nil,
        outcome: Outcome = .freed,
        note: String? = nil
    ) -> JournalEntry {
        JournalEntry(
            id: id, kind: kind, identifier: identifier, name: name, bytes: bytes, date: date,
            copyPath: copyPath, sha256: sha256, outcome: outcome, note: note)
    }
}

/// Новый пустой временный каталог для теста.
func tmpDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "WipeWipeTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

extension PhotoKey {
    /// Фикстурный ключ: имя задаёт идентичность, остальное — по умолчанию.
    static func fixture(
        _ name: String = "IMG_0001.HEIC", size: Int64 = 1_000,
        created: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> PhotoKey {
        PhotoKey(name: name, size: size, created: created)
    }
}

extension PhotoAnalysis {
    /// Единственный фикстурный конструктор `PhotoAnalysis`; все параметры со значениями по умолчанию.
    static func fixture(
        dHash: UInt64 = 0xF0F0_F0F0_0F0F_0F0F, featurePrint: Data = Data([1, 2, 3, 4]),
        blurVariance: Double = 250, overallScore: Float = 0.2, isUtility: Bool = false,
        version: Int = ImagePrimitives.analysisVersion
    ) -> PhotoAnalysis {
        PhotoAnalysis(
            dHash: dHash, featurePrint: featurePrint, blurVariance: blurVariance,
            overallScore: overallScore, isUtility: isUtility, version: version)
    }

    static let fixture = PhotoAnalysis.fixture()
}

/// Готовые наборы фото + анализа для тестов находок.
enum Scenario {
    static let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    /// Реальный featureprint (одинаковый для «похожих» кадров); считается один раз.
    static let sharedPrint: Data = {
        // swiftlint:disable:next force_try
        try! ImagePrimitives.featurePrint(TestImages.scene(seed: 1))
    }()

    static func pair(
        _ items: [PhotoItem], analyses: [PhotoAnalysis]
    ) -> ([PhotoItem], [PhotoKey: PhotoAnalysis]) {
        var map: [PhotoKey: PhotoAnalysis] = [:]
        for (item, a) in zip(items, analyses) { map[item.key] = a }
        return (items, map)
    }

    /// Два кадра с разницей 10 с, одинаковый featureprint, разные dHash и размеры; `scores` — по имени.
    static func similarPair(scores: [String: Float]) -> ([PhotoItem], [PhotoKey: PhotoAnalysis]) {
        let a = PhotoItem.fixture(name: "a", size: 1_000, created: t0)
        let b = PhotoItem.fixture(name: "b", size: 2_000, created: t0 + 10)
        return pair(
            [a, b],
            analyses: [
                .fixture(dHash: 1, featurePrint: sharedPrint, overallScore: scores["a"] ?? 0),
                .fixture(dHash: 2, featurePrint: sharedPrint, overallScore: scores["b"] ?? 0),
            ])
    }

    /// Два файла одинакового размера и dHash (и одинаковый featureprint, чтобы они были бы и «похожими»).
    static func exactDuplicates() -> ([PhotoItem], [PhotoKey: PhotoAnalysis]) {
        let a = PhotoItem.fixture(name: "a", size: 1_000, created: t0)
        let b = PhotoItem.fixture(name: "b", size: 1_000, created: t0 + 5)
        return pair(
            [a, b],
            analyses: [
                .fixture(dHash: 7, featurePrint: sharedPrint), .fixture(dHash: 7, featurePrint: sharedPrint),
            ])
    }
}

extension AppInfo {
    /// Единственный фикстурный конструктор `AppInfo` для тестов; все параметры со значениями по умолчанию.
    static func fixture(
        _ bundleID: String = "com.example.app", name: String? = nil, version: String = "1.0",
        s: Int64 = 1_000, d: Int64 = 0, files: Bool = false
    ) -> AppInfo {
        AppInfo(
            bundleID: bundleID, name: name ?? bundleID, version: version,
            staticBytes: s, dynamicBytes: d, fileSharingEnabled: files)
    }
}
