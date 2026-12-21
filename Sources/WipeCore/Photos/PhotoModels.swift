import Foundation

/// Стабильный ключ файла фото между подключениями: имя + размер + дата создания (целые секунды).
public struct PhotoKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let name: String
    public let size: Int64
    /// Округлена вниз до целых секунд, чтобы равенство ключей совпадало с `description`.
    public let created: Date

    public init(name: String, size: Int64, created: Date) {
        self.name = name
        self.size = size
        self.created = Date(timeIntervalSince1970: created.timeIntervalSince1970.rounded(.down))
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try c.decode(String.self, forKey: .name),
            size: try c.decode(Int64.self, forKey: .size),
            created: try c.decode(Date.self, forKey: .created))
    }

    /// "name|size|epochSeconds"
    public var description: String { "\(name)|\(size)|\(Int64(created.timeIntervalSince1970))" }
}

/// Скриншоты определяет ScreenshotDetector (Task 10).
public enum PhotoKind: String, Sendable, Codable { case photo, video, livePhoto }

public struct PhotoItem: Identifiable, Hashable, Sendable {
    public let key: PhotoKey
    public var id: PhotoKey { key }
    /// "/DCIM/100APPLE/IMG_0001.HEIC", если удалось сопоставить.
    public let dcimPath: String?
    /// "public.heic", "public.png", "com.apple.quicktime-movie"…
    public let uti: String
    public let pixelWidth: Int, pixelHeight: Int
    /// Для видео.
    public let durationSeconds: Double?
    /// Live Photo (HEIC + MOV) — общий ID; серии (burst) не группируются, правки — спутники AAE.
    public let groupID: String?
    public let kind: PhotoKind

    public init(
        key: PhotoKey, dcimPath: String?, uti: String, pixelWidth: Int, pixelHeight: Int,
        durationSeconds: Double?, groupID: String?, kind: PhotoKind
    ) {
        self.key = key
        self.dcimPath = dcimPath
        self.uti = uti
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
        self.groupID = groupID
        self.kind = kind
    }
}

public enum DeletionMode: String, Sendable { case recentlyDeleted, permanent }

/// Дополняет выбор всеми файлами тех же групп (Live Photo = фото + видео удаляются/выгружаются вместе).
/// Порядок — как в `all`; выбранные, которых нет в `all`, — в конце. Без повторов.
public func expandGroups(_ selected: [PhotoItem], in all: [PhotoItem]) -> [PhotoItem] {
    let groups = Set(selected.compactMap(\.groupID))
    let selectedKeys = Set(selected.map(\.key))
    var seen = Set<PhotoKey>()
    var result: [PhotoItem] = []
    for item in all where selectedKeys.contains(item.key) || item.groupID.map(groups.contains) == true {
        if seen.insert(item.key).inserted { result.append(item) }
    }
    for item in selected where seen.insert(item.key).inserted { result.append(item) }
    return result
}
