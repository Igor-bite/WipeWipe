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
