import Foundation
import Testing
@testable import WipeCore

private func makeDefaults() -> UserDefaults {
    let name = "wipewipe.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@Test func settingsDefaultsWhenEmpty() {
    let s = AppSettings.load(from: makeDefaults())
    #expect(s.archiveRoot == nil)
    #expect(s.largeVideoBytes == 200_000_000)
}

@Test func settingsRoundTrip() {
    let d = makeDefaults()
    var s = AppSettings()
    s.archiveRoot = URL(filePath: "/Volumes/Архив/iPhone")
    s.largeVideoBytes = 500_000_000
    s.save(to: d)
    #expect(d.string(forKey: "archiveRoot") == "/Volumes/Архив/iPhone")
    #expect(d.object(forKey: "largeVideoBytes") as? Int64 == 500_000_000 || d.integer(forKey: "largeVideoBytes") == 500_000_000)
    #expect(AppSettings.load(from: d) == s)
}

@Test func settingsSaveClearsArchiveRootAndRejectsNonPositiveThreshold() {
    let d = makeDefaults()
    d.set("/tmp/x", forKey: "archiveRoot")
    d.set(0, forKey: "largeVideoBytes")
    #expect(AppSettings.load(from: d).largeVideoBytes == 200_000_000)
    var s = AppSettings.load(from: d)
    s.archiveRoot = nil
    s.save(to: d)
    #expect(d.string(forKey: "archiveRoot") == nil)
}

@Test func settingsKeepCheckFoldersAndOptions() {
    let d = makeDefaults()
    let empty = AppSettings.load(from: d)
    #expect(empty.checkDestination && empty.checkFolders.isEmpty && !empty.visualCheck)
    #expect(empty.thumbnailSize == AppSettings.defaultThumbnailSize)
    var s = empty
    s.archiveRoot = URL(filePath: "/Volumes/SSD/iPhone")
    s.archiveBookmark = Data([1, 2])
    s.checkDestination = false
    s.checkFolders = [FolderRef(path: "/Volumes/NAS/Фото", bookmark: Data([3]))]
    s.visualCheck = true
    s.thumbnailSize = 200
    s.save(to: d)
    #expect(AppSettings.load(from: d) == s)
}

@Test func changingArchiveRootDropsItsBookmark() {
    var s = AppSettings(archiveRoot: URL(filePath: "/a"))
    s.archiveBookmark = Data([1])
    s.archiveRoot = URL(filePath: "/a")
    #expect(s.archiveBookmark != nil)
    s.archiveRoot = URL(filePath: "/b")
    #expect(s.archiveBookmark == nil)
}

@Test func folderIsFoundAfterRenameAndFallsBackToPath() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "folder-ref-\(UUID().uuidString)")
    let old = root.appending(path: "Фото"), new = root.appending(path: "Снимки")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let ref = FolderRef(old)
    try FileManager.default.moveItem(at: old, to: new)
    #expect(ref.resolve().resolvingSymlinksInPath().path == new.resolvingSymlinksInPath().path)
    try FileManager.default.removeItem(at: new)
    #expect(ref.resolve().path == old.path)
}

@Test func folderInTrashIsNotUsed() {
    #expect(FolderRef.isInTrash(URL(filePath: "/Volumes/SSD/.Trashes/502/iPhone")))
    #expect(FolderRef.isInTrash(URL(filePath: "/Users/x/.Trash/iPhone")))
    #expect(!FolderRef.isInTrash(URL(filePath: "/Volumes/SSD/iPhone")))
}

@Test func cancelledBlockingWorkReturnsAtOnce() async throws {
    let gate = DispatchSemaphore(value: 0)
    let task = Task { try await blockingIO { _ in gate.wait() } }   // «зависший» диск
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    gate.signal()
    #expect(try await blockingIO { _ in 7 } == 7)
}
