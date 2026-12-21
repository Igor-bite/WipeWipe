import UniformTypeIdentifiers
import WipeCore

// Чистые правила сопоставления данных ImageCaptureCore с моделями WipeCore (тестируются без устройства).

/// UDID и серийный номер: без "-", в верхнем регистре.
func normalizedDeviceID(_ s: String) -> String {
    s.replacingOccurrences(of: "-", with: "").uppercased()
}

/// `ICDevice.serialNumberString` совпадает с UDID lockdown.
/// На iOS 26 ImageCaptureCore отдаёт UDID вида `XXXXXXXX-YYYY…` с отброшенными ведущими нулями частей
/// (`00008120-01A2B3C4D5E6F7E` при UDID `00008120-001A2B3C4D5E6F7E`, docs/device-findings.md), поэтому
/// UDID с одинаковым числом частей через «-» сравниваются по частям без ведущих нулей.
func cameraMatches(serial: String?, udid: String) -> Bool {
    guard let serial else { return false }
    let s = normalizedDeviceID(serial)
    guard !s.isEmpty else { return false }
    if s == normalizedDeviceID(udid) { return true }
    let a = serial.split(separator: "-"), b = udid.split(separator: "-")
    guard a.count > 1, a.count == b.count else { return false }
    func trimmed(_ part: Substring) -> String {
        let t = part.uppercased().drop { $0 == "0" }
        return t.isEmpty ? "0" : String(t)
    }
    return zip(a, b).allSatisfy { trimmed($0) == trimmed($1) }
}

/// iOS снимает ограничение доступа (`isAccessRestrictedAppleDevice`) только после запроса сессии с Mac
/// при разблокированном экране (docs/device-findings.md). Запрашиваем, пока ограничено и сессии нет,
/// не чаще `minInterval`.
func shouldRequestAccess(
    restricted: Bool, hasOpenSession: Bool, lastRequest: ContinuousClock.Instant?,
    now: ContinuousClock.Instant, minInterval: Duration
) -> Bool {
    guard restricted, !hasOpenSession else { return false }
    guard let lastRequest else { return true }
    return now - lastRequest >= minInterval
}

/// Состояние камеры ImageCaptureCore для `DeviceSession`: нет совпавшей камеры → absent.
func cameraStatus(found: Bool, restricted: Bool) -> CameraStatus {
    guard found else { return .absent }
    return restricted ? .restricted : .ready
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

/// Цели удаления: все элементы должны быть из текущего каталога; выбор расширяется до целых групп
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

struct DeletionPlan: Equatable {
    /// Что отдать ImageCaptureCore: ровно переданные элементы текущего каталога, без уже удалённого.
    let toDelete: [PhotoItem]
    /// Запрошенные ключи, уже удалённые в этой сессии: возвращаются как удалённые без обращения к устройству.
    let alreadyDeleted: Set<PhotoKey>
}

/// Удаляется **ровно** переданное (по ключу, элементы берутся из каталога) — без расширения до групп:
/// целостность групп обеспечивает вызывающий (единица конвейера — целая группа, сверенная по своему
/// снимку каталога). Каталог источника мог перестроиться посреди операции, и расширение по нему удалило бы
/// члена группы без проверенной копии и без строки журнала.
///
/// Идемпотентно в пределах сессии: ключи, уже удалённые этим источником, возвращаются без обращения к
/// устройству. Ключи, которых нет ни в каталоге, ни среди удалённых, пропускаются (не удаляются и не
/// возвращаются); ошибка — только если не осталось ничего.
func planDeletion(_ items: [PhotoItem], catalog: [PhotoItem], deletedKeys: Set<PhotoKey>) throws -> DeletionPlan {
    let already = Set(items.map(\.key).filter(deletedKeys.contains))
    let byKey = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    var seen = Set<PhotoKey>()
    let toDelete = items.compactMap { item -> PhotoItem? in
        guard !already.contains(item.key), seen.insert(item.key).inserted else { return nil }
        return byKey[item.key]
    }
    if toDelete.isEmpty, already.isEmpty, let first = items.first {
        throw DeviceError.service("фото не из текущего каталога: \(first.key.name)")
    }
    return DeletionPlan(toDelete: toDelete, alreadyDeleted: already)
}

/// Файлы для `download`: только сам элемент и его не-медиа спутники (AAE/XMP), без пары по группе.
func downloadTargets<F>(for key: PhotoKey, lookup: (PhotoKey) -> CatalogPart<F>?) throws -> [F] {
    guard let part = lookup(key) else { throw DeviceError.service("фото не из текущего каталога: \(key.name)") }
    return [part.file] + part.attachments
}

/// Имя, которого нет среди `existing`: "IMG_1.HEIC" → "IMG_1-1.HEIC" → "IMG_1-2.HEIC"…
func uniqueFilename(_ name: String, existing: Set<String>) -> String {
    guard existing.contains(name) else { return name }
    let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
    let stem = dot.map { String(name[..<$0]) } ?? name
    let ext = dot.map { String(name[$0...]) } ?? ""
    var n = 1
    while existing.contains("\(stem)-\(n)\(ext)") { n += 1 }
    return "\(stem)-\(n)\(ext)"
}
