import Testing
import WipeCore
@testable import DeviceAccess

// R10: сопоставление ICCameraDevice.serialNumberString с UDID.
@Test func cameraMatchesUDIDIgnoringDashesAndCase() {
    #expect(cameraMatches(serial: "00008110-001A2B3C4D5E801E", udid: "00008110001a2b3c4d5e801e"))
    #expect(cameraMatches(serial: "00008110001A2B3C4D5E801E", udid: "00008110-001A2B3C4D5E801E"))
    #expect(cameraMatches(serial: "abcdef0123456789abcdef0123456789abcdef01", udid: "ABCDEF0123456789ABCDEF0123456789ABCDEF01"))
}

// Реальный iPhone 14 Pro (iOS 26.6.2): ImageCaptureCore отбрасывает ведущий ноль второй части UDID.
@Test func cameraMatchesUDIDWhenICCStripsLeadingZerosOfASegment() {
    #expect(cameraMatches(serial: "00008120-01A2B3C4D5E6F7E", udid: "00008120-001A2B3C4D5E6F7E"))
    #expect(cameraMatches(serial: "8120-1A2B3C4D5E6F7E", udid: "00008120-001A2B3C4D5E6F7E"))
    // Другая вторая часть — не совпадает, даже с учётом нулей.
    #expect(!cameraMatches(serial: "00008120-01A2B3C4D5E6F7F", udid: "00008120-001A2B3C4D5E6F7E"))
    // Разное число частей — сравниваем только без дефисов, нули не отбрасываем.
    #expect(!cameraMatches(serial: "0000812001A2B3C4D5E6F7E", udid: "00008120-001A2B3C4D5E6F7E"))
}

@Test func cameraDoesNotMatchOtherOrMissingSerial() {
    #expect(!cameraMatches(serial: "00008110-001A2B3C4D5E801F", udid: "00008110-001A2B3C4D5E801E"))
    #expect(!cameraMatches(serial: nil, udid: "00008110-001A2B3C4D5E801E"))
    #expect(!cameraMatches(serial: "", udid: ""))
    #expect(!cameraMatches(serial: "--", udid: ""))
}

// R9: превью или оригинал для анализа.
@Test func analysisUsesThumbnailWhenLargeEnough() {
    #expect(analysisImagePlan(thumbnailLongestSide: 1024, maxPixel: 1024, isVideo: false) == .useThumbnail)
    #expect(analysisImagePlan(thumbnailLongestSide: 512, maxPixel: 1024, isVideo: false) == .useThumbnail)
    // maxPixel меньше 512 — порог равен maxPixel.
    #expect(analysisImagePlan(thumbnailLongestSide: 256, maxPixel: 256, isVideo: false) == .useThumbnail)
}

@Test func analysisFallsBackToOriginalWhenThumbnailSmallOrMissing() {
    #expect(analysisImagePlan(thumbnailLongestSide: 511, maxPixel: 1024, isVideo: false) == .downloadOriginal)
    #expect(analysisImagePlan(thumbnailLongestSide: 160, maxPixel: 512, isVideo: false) == .downloadOriginal)
    #expect(analysisImagePlan(thumbnailLongestSide: 255, maxPixel: 256, isVideo: false) == .downloadOriginal)
    #expect(analysisImagePlan(thumbnailLongestSide: nil, maxPixel: 1024, isVideo: false) == .downloadOriginal)
}

@Test func analysisNeverDownloadsVideoOriginals() {
    #expect(analysisImagePlan(thumbnailLongestSide: 160, maxPixel: 1024, isVideo: true) == .useThumbnail)
    #expect(analysisImagePlan(thumbnailLongestSide: nil, maxPixel: 1024, isVideo: true) == .fail)
}

// Тип файла по UTI и группе.
@Test func kindsByUTIAndGroup() {
    let kinds = assignKinds([
        (uti: "public.heic", groupID: "G1"),
        (uti: "com.apple.quicktime-movie", groupID: "G1"),
        (uti: "public.heic", groupID: "G2"),
        (uti: "public.jpeg", groupID: "G2"),
        (uti: "com.apple.quicktime-movie", groupID: nil),
        (uti: "public.png", groupID: nil),
        (uti: "public.mpeg-4", groupID: "G3"),
    ])
    #expect(kinds == [.livePhoto, .livePhoto, .photo, .photo, .video, .photo, .video])
}

@Test func mediaUTIs() {
    #expect(isMediaUTI("public.heic"))
    #expect(isMediaUTI("com.apple.quicktime-movie"))
    #expect(!isMediaUTI("public.xml"))
    #expect(!isMediaUTI("com.apple.photos.aae.not-registered"))
    #expect(isVideoUTI("public.mpeg-4"))
    #expect(!isVideoUTI("public.heic"))
}

// iOS снимает ограничение доступа (isAccessRestrictedAppleDevice) только после запроса сессии с Mac
// (проверено на iPhone15,2 / iOS 26.6.2: openSession → -9943 «Please unlock», затем
// cameraDeviceDidRemoveAccessRestriction и READY). Запрашиваем сами, не чаще minInterval.
@Test func accessIsRequestedOnlyWhenRestrictedWithoutSessionAndThrottled() {
    let t0 = ContinuousClock.now
    #expect(shouldRequestAccess(restricted: true, hasOpenSession: false, lastRequest: nil, now: t0, minInterval: .seconds(10)))
    #expect(!shouldRequestAccess(restricted: false, hasOpenSession: false, lastRequest: nil, now: t0, minInterval: .seconds(10)))
    #expect(!shouldRequestAccess(restricted: true, hasOpenSession: true, lastRequest: nil, now: t0, minInterval: .seconds(10)))
    #expect(!shouldRequestAccess(restricted: true, hasOpenSession: false, lastRequest: t0, now: t0 + .seconds(9), minInterval: .seconds(10)))
    #expect(shouldRequestAccess(restricted: true, hasOpenSession: false, lastRequest: t0, now: t0 + .seconds(10), minInterval: .seconds(10)))
}
