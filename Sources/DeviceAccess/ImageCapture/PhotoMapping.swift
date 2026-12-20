import UniformTypeIdentifiers
import WipeCore

// Чистые правила сопоставления данных ImageCaptureCore с моделями WipeCore (тестируются без устройства).

/// UDID и серийный номер: без "-", в верхнем регистре.
func normalizedDeviceID(_ s: String) -> String {
    s.replacingOccurrences(of: "-", with: "").uppercased()
}

/// `ICDevice.serialNumberString` совпадает с UDID lockdown (проверить на устройстве — docs/device-findings.md).
func cameraMatches(serial: String?, udid: String) -> Bool {
    guard let serial else { return false }
    let s = normalizedDeviceID(serial)
    return !s.isEmpty && s == normalizedDeviceID(udid)
}

enum AnalysisImagePlan: Equatable {
    case useThumbnail, downloadOriginal, fail
}

/// Превью годится, если его длинная сторона ≥ min(maxPixel, 512). Иначе для фото качается оригинал;
/// оригиналы видео ради анализа не качаются никогда.
func analysisImagePlan(thumbnailLongestSide: Int?, maxPixel: Int, isVideo: Bool) -> AnalysisImagePlan {
    if isVideo { return thumbnailLongestSide == nil ? .fail : .useThumbnail }
    guard let side = thumbnailLongestSide else { return .downloadOriginal }
    return side >= min(maxPixel, 512) ? .useThumbnail : .downloadOriginal
}

func isVideoUTI(_ uti: String) -> Bool {
    UTType(uti)?.conforms(to: .audiovisualContent) ?? false
}

/// Фото или видео (а не AAE/XMP-спутник с настройками правки).
func isMediaUTI(_ uti: String) -> Bool {
    guard let t = UTType(uti) else { return false }
    return t.conforms(to: .image) || t.conforms(to: .audiovisualContent)
}

/// Видео — по UTI; Live Photo — обе части группы, в которой есть и фото, и видео.
func assignKinds(_ parts: [(uti: String, groupID: String?)]) -> [PhotoKind] {
    var hasPhoto = Set<String>(), hasVideo = Set<String>()
    for p in parts {
        guard let g = p.groupID else { continue }
        if isVideoUTI(p.uti) { hasVideo.insert(g) } else { hasPhoto.insert(g) }
    }
    return parts.map { p in
        if let g = p.groupID, hasPhoto.contains(g), hasVideo.contains(g) { return .livePhoto }
        return isVideoUTI(p.uti) ? .video : .photo
    }
}

/// Файл каталога ImageCaptureCore в виде простых значений; `F` — ссылка на исходный объект.
struct CatalogInput<F> {
    let file: F
    let key: PhotoKey
    let uti: String
    let groupUUID: String?
    /// `sidecarFiles` (их собственные `sidecars` не используются).
    let sidecars: [CatalogInput<F>]
}

struct CatalogPart<F> {
    let file: F
    let key: PhotoKey
    let uti: String
    let groupID: String?
    let kind: PhotoKind
    /// Не-медиа спутники (AAE/XMP), которых нет в списке: выгружаются и удаляются с файлом.
    let attachments: [F]
}

/// Собирает элементы каталога из `mediaFiles`:
/// - основной файл и его фото/видео-спутники (например, MOV Live Photo) получают общий groupID —
///   независимо от того, есть ли спутник в списке: `groupUUID` основного, иначе спутника,
///   иначе синтетический `sidecar:<ключ основного>`;
/// - спутник, которого нет в списке, становится элементом сразу после основного;
/// - не-медиа спутники прикрепляются к основному;
/// - повтор ключа отбрасывается (первый побеждает).
func assembleCatalog<F>(_ files: [CatalogInput<F>]) -> [CatalogPart<F>] {
    let listed = Set(files.map(\.key))
    var groupOf: [PhotoKey: String] = [:]
    for f in files {
        let media = f.sidecars.filter { isMediaUTI($0.uti) }
        guard !media.isEmpty else { continue }
        let g = groupOf[f.key] ?? f.groupUUID ?? media.lazy.compactMap(\.groupUUID).first ?? "sidecar:\(f.key)"
        groupOf[f.key] = g
        for s in media where groupOf[s.key] == nil { groupOf[s.key] = g }
    }
    var seen = Set<PhotoKey>()
    var staged: [(input: CatalogInput<F>, group: String?, attachments: [F])] = []
    for f in files {
        guard seen.insert(f.key).inserted else { continue }
        let attachments = f.sidecars.filter { !isMediaUTI($0.uti) && !listed.contains($0.key) }.map(\.file)
        staged.append((f, groupOf[f.key] ?? f.groupUUID, attachments))
        for s in f.sidecars where isMediaUTI(s.uti) && !listed.contains(s.key) && seen.insert(s.key).inserted {
            staged.append((s, groupOf[s.key] ?? s.groupUUID, []))
        }
    }
    let kinds = assignKinds(staged.map { (uti: $0.input.uti, groupID: $0.group) })
    return zip(staged, kinds).map { s, kind in
        CatalogPart(
            file: s.input.file, key: s.input.key, uti: s.input.uti, groupID: s.group, kind: kind,
            attachments: s.attachments)
    }
}

/// Цели выгрузки/удаления: все элементы должны быть из текущего каталога; выбор расширяется до целых групп
/// (Live Photo никогда не разрывается). Группы берутся из каталога, а не из переданных копий.
func expandTargets(_ items: [PhotoItem], catalog: [PhotoItem]) throws -> [PhotoItem] {
    let byKey = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    let current = try items.map { item in
        guard let c = byKey[item.key] else {
            throw DeviceError.service("фото не из текущего каталога: \(item.key.name)")
        }
        return c
    }
    return expandGroups(current, in: catalog)
}
