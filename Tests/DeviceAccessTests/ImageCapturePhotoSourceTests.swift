import Foundation
import Testing
import WipeCore
@testable import DeviceAccess

/// Пустая ФС: до неё тесты не доходят.
private struct EmptyFS: ReadOnlyRemoteFileSystem {
    func list(_ path: String) async throws -> [RemoteEntry] { [] }
    func info(_ path: String) async throws -> RemoteEntry { throw DeviceError.notFound }
    func download(_ path: String, to local: URL) async throws { throw DeviceError.notFound }
    func sha256(_ path: String) async throws -> String { throw DeviceError.notFound }
}

private let stranger = PhotoItem(
    key: PhotoKey(name: "IMG_1.HEIC", size: 1, created: Date(timeIntervalSince1970: 0)),
    dcimPath: nil, uti: "public.heic", pixelWidth: 1, pixelHeight: 1,
    durationSeconds: nil, groupID: nil, kind: .photo)

@MainActor @Test func deleteRefusesItemsOutsideCurrentCatalog() async {
    let source = ImageCapturePhotoSource(udid: "UDID", media: EmptyFS(), deletionMode: .recentlyDeleted)
    await #expect(throws: DeviceError.service("фото не из текущего каталога: IMG_1.HEIC")) {
        _ = try await source.delete([stranger])
    }
    await #expect(throws: DeviceError.service("фото не из текущего каталога: IMG_1.HEIC")) {
        _ = try await source.download(stranger, to: FileManager.default.temporaryDirectory)
    }
}

@Test func deletionModeDefaultIsConservative() {
    #expect(DeviceFindings.photoDeletionMode == .recentlyDeleted)
}

@Test func cameraStatusMapping() {
    #expect(cameraStatus(found: false, restricted: false) == .absent)
    #expect(cameraStatus(found: false, restricted: true) == .absent)
    #expect(cameraStatus(found: true, restricted: true) == .restricted)
    #expect(cameraStatus(found: true, restricted: false) == .ready)
}
