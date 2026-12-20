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
