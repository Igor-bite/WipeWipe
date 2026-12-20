import Foundation
import Testing
import WipeCore

@Test func dcimIndexFindsUniqueNameRecursively() async throws {
    let fs = FakeRemoteFS(files: [
        "/DCIM/100APPLE/IMG_0001.HEIC": Data(count: 10),
        "/DCIM/100APPLE/IMG_0001.MOV": Data(count: 20),
        "/DCIM/101APPLE/sub/IMG_0500.PNG": Data(count: 5),
    ])
    let index = try await DCIMIndex.build(from: fs)
    #expect(index.path(name: "IMG_0001.HEIC", size: 10) == "/DCIM/100APPLE/IMG_0001.HEIC")
    #expect(index.path(name: "IMG_0500.PNG", size: 5) == "/DCIM/101APPLE/sub/IMG_0500.PNG")
    #expect(index.path(name: "IMG_9999.HEIC", size: 10) == nil)
}

@Test func dcimIndexSingleNameIgnoresSizeMismatch() async throws {
    // Сверка копии всё равно проверит размер и SHA-256; путь нужен, чтобы её провести.
    let fs = FakeRemoteFS(files: ["/DCIM/100APPLE/IMG_0001.HEIC": Data(count: 10)])
    let index = try await DCIMIndex.build(from: fs)
    #expect(index.path(name: "IMG_0001.HEIC", size: 11) == "/DCIM/100APPLE/IMG_0001.HEIC")
}

@Test func dcimIndexDuplicateNamesResolvedBySize() async throws {
    let fs = FakeRemoteFS(files: [
        "/DCIM/100APPLE/IMG_0001.HEIC": Data(count: 10),
        "/DCIM/101APPLE/IMG_0001.HEIC": Data(count: 30),
        "/DCIM/102APPLE/IMG_0002.HEIC": Data(count: 7),
        "/DCIM/103APPLE/IMG_0002.HEIC": Data(count: 7),
    ])
    let index = try await DCIMIndex.build(from: fs)
    #expect(index.path(name: "IMG_0001.HEIC", size: 30) == "/DCIM/101APPLE/IMG_0001.HEIC")
    #expect(index.path(name: "IMG_0001.HEIC", size: 99) == nil)
    // Одинаковые имя и размер в двух папках — неоднозначно.
    #expect(index.path(name: "IMG_0002.HEIC", size: 7) == nil)
}
