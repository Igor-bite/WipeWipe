import Foundation
import Synchronization
import Testing
@testable import WipeCore

/// Фото на фейковом телефоне: каталог ImageCapture (`FakePhotoSource`) + DCIM для сверки (`FakeRemoteFS`).
private struct PhotoEnv {
    let root = tmpDir()
    let journal = try! JournalStore.inMemory()
    let source: FakePhotoSource
    let media: FakeRemoteFS
    let catalog: [PhotoItem]
    let ops: PhotoOperations

    /// `dcim`: содержимое в DCIM по пути (по умолчанию — то же, что у фото, по его `dcimPath`).
    init(
        _ photos: [(PhotoItem, String)], attachments: [PhotoKey: [String: String]] = [:],
        dcimOverride: [String: String] = [:], deletionMode: DeletionMode = .recentlyDeleted,
        readEntries: (@Sendable (JournalStore) throws -> [JournalEntry])? = nil
    ) {
        source = FakePhotoSource(items: photos, attachments: attachments, deletionMode: deletionMode)
        var dcim: [String: Data] = [:]
        for (item, text) in photos { if let p = item.dcimPath { dcim[p] = Data(text.utf8) } }
        for (p, text) in dcimOverride { dcim[p] = Data(text.utf8) }
        media = FakeRemoteFS(files: dcim)
        catalog = photos.map(\.0)
        let journal = journal
        ops = PhotoOperations(
            source: source, media: media, journal: journal,
            readEntries: readEntries.map { read in { @Sendable in try read(journal) } })
    }

    func archived(_ item: PhotoItem) -> URL { ArchiveLayout.photoURL(root: root, name: item.key.name, created: item.key.created) }

    func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Обычные файлы архива (без служебных скрытых), относительные пути, отсортировано.
    func archiveFiles() -> [String] {
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else { return [] }
        return e.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { String($0.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1)) }
            .sorted()
    }

    var hiddenLeftovers: Bool {
        FileManager.default.fileExists(atPath: root.appending(path: ".wipewipe-tmp").path)
            || FileManager.default.fileExists(atPath: root.appending(path: ".wipewipe-attachments").path)
    }
}

private func photo(_ name: String, _ text: String, group: String? = nil, dcim: Bool = true) -> (PhotoItem, String) {
    (PhotoItem.fixture(name: name, size: Int64(text.utf8.count), dcimPath: dcim ? "/DCIM/100APPLE/\(name)" : nil, group: group),
     text)
}

struct PhotoOperationsTests {
    @Test func deletableMapsPhotoItem() {
        let root = URL(filePath: "/archive")
        let item = PhotoItem.fixture(name: "IMG_0007.MOV", size: 42, group: "G")
        let d = deletable(item, archiveRoot: root)
        #expect(d.kind == .photo)
        #expect(d.identifier == item.key.description)
        #expect(d.name == "IMG_0007.MOV")
        #expect(d.bytes == 42)
        #expect(d.groupID == "G")
        #expect(d.archiveURL == ArchiveLayout.photoURL(root: root, name: "IMG_0007.MOV", created: item.key.created))
    }

    @Test func deletionOutcomeFollowsDeletionMode() {
        #expect(photoDeletionOutcome(.recentlyDeleted) == .pendingRecentlyDeleted)
        #expect(photoDeletionOutcome(.permanent) == .freed)
    }

    @Test func exportPlacesMainAndAttachmentTogether() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        let r = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.exportedOnly == [p.0.key.description])
        let main = env.archived(p.0)
        #expect(env.text(main) == "MAIN")
        #expect(env.text(main.deletingLastPathComponent().appending(path: "IMG_0001.AAE")) == "EDIT")
        #expect(env.archiveFiles().count == 2)
        #expect(main.path.contains("/Фото/"))
        #expect(!env.hiddenLeftovers)
        #expect(env.source.remaining == ["IMG_0001.HEIC"])
    }

    @Test func repeatedExportDoesNotDuplicate() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        _ = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        _ = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(env.archiveFiles().count == 2)
    }

    @Test func deleteWithCopyRemovesOnlyVerified() async throws {
        let a = photo("IMG_0001.HEIC", "AAA"), b = photo("IMG_0002.HEIC", "BBB")
        let env = PhotoEnv([a, b], dcimOverride: ["/DCIM/100APPLE/IMG_0002.HEIC": "XXX"])
        let r = try await env.ops.delete([a.0, b.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == [a.0.key.description])
        #expect(r.failedVerification == [b.0.key.description])
        #expect(env.source.remaining == ["IMG_0002.HEIC"])
        #expect(env.text(env.archived(a.0)) == "AAA")
        #expect(try env.journal.totals().pending == 3)
    }

    @Test func selectingOneLivePhotoMemberDeletesBoth() async throws {
        let heic = photo("IMG_0003.HEIC", "PHOTO", group: "L"), mov = photo("IMG_0003.MOV", "VIDEO", group: "L")
        let other = photo("IMG_0004.HEIC", "KEEP")
        let env = PhotoEnv([heic, mov, other])
        let r = try await env.ops.delete([heic.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(Set(r.deleted) == [heic.0.key.description, mov.0.key.description])
        #expect(env.source.remaining == ["IMG_0004.HEIC"])
        #expect(env.source.deleteCalls == [["IMG_0003.HEIC", "IMG_0003.MOV"]])
        #expect(env.text(env.archived(mov.0)) == "VIDEO")
    }

    @Test func deleteRemovesOnlyPipelineUnitEvenIfSourceGroupsDiffer() async throws {
        // В каталоге источника HEIC и MOV — группа, а в снимке приложения MOV ещё не было (каталог
        // перестроился посреди операции): удаляется ровно сверенное, MOV без копии и журнала остаётся.
        let heic = photo("IMG_0003.HEIC", "PHOTO", group: "L"), mov = photo("IMG_0003.MOV", "VIDEO", group: "L")
        let env = PhotoEnv([heic, mov])
        let r = try await env.ops.delete([heic.0], catalog: [heic.0], keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == [heic.0.key.description])
        #expect(env.source.remaining == ["IMG_0003.MOV"])
        #expect(env.source.deleteCalls == [["IMG_0003.HEIC"]])
    }

    @Test func missingDCIMPathFailsVerificationAndKeepsPhoto() async throws {
        let p = photo("IMG_0005.HEIC", "MAIN", dcim: false)
        let env = PhotoEnv([p])
        let r = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.failedVerification == [p.0.key.description])
        #expect(r.deleted.isEmpty)
        #expect(env.source.remaining == ["IMG_0005.HEIC"])
        #expect(env.source.deleteCalls.isEmpty)
    }

    @Test func permanentModeRecordsFreed() async throws {
        let p = photo("IMG_0001.HEIC", "AAA")
        let env = PhotoEnv([p], deletionMode: .permanent)
        _ = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: false, archiveRoot: nil)
        #expect(try env.journal.totals() == JournalTotals(freed: 3, pending: 0))
    }

    @Test func deleteWithoutCopyNeedsNoArchiveAndDownloadsNothing() async throws {
        let p = photo("IMG_0001.HEIC", "AAA")
        let env = PhotoEnv([p])
        let r = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: false, archiveRoot: nil)
        #expect(r.deleted == [p.0.key.description])
        #expect(env.source.remaining.isEmpty)
        #expect(env.archiveFiles().isEmpty)
    }

    @Test func deleteWithCopyRequiresArchiveRoot() async throws {
        let p = photo("IMG_0001.HEIC", "AAA")
        let env = PhotoEnv([p])
        await #expect(throws: PhotoOperationError.noArchiveRoot) {
            try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: nil)
        }
        #expect(env.source.remaining == ["IMG_0001.HEIC"])
    }

    @Test func deleteErrorWithNothingDeletedIsFailed() async throws {
        let p = photo("IMG_0001.HEIC", "AAA")
        let env = PhotoEnv([p])
        env.source.deleteError = DeviceError.disconnected
        await #expect(throws: DeviceError.disconnected) {
            try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        }
        #expect(try env.journal.all().first?.outcome == .failed)
        // Копия сделана до удаления и осталась в архиве.
        #expect(env.text(env.archived(p.0)) == "AAA")
    }

    // MARK: - Адаптер напрямую

    @Test func adapterDeleteReturnsDeletedEvenIfSomeIdentifiersUnknown() async throws {
        let p = photo("IMG_0001.HEIC", "AAA")
        let env = PhotoEnv([p])
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [p.0.key.description: p.0],
            stashDirectory: env.root.appending(path: "stash"))
        let known = deletable(p.0, archiveRoot: env.root)
        let unknown = deletable(PhotoItem.fixture(name: "GHOST.HEIC"), archiveRoot: env.root)
        let deleted = try await adapter.operations.delete([known, unknown])
        #expect(deleted == [p.0.key.description])
    }

    @Test func adapterDeleteThrowsWhenNothingKnown() async throws {
        let env = PhotoEnv([])
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [:], stashDirectory: env.root.appending(path: "stash"))
        await #expect(throws: PhotoOperationError.self) {
            _ = try await adapter.operations.delete([deletable(PhotoItem.fixture(), archiveRoot: env.root)])
        }
        #expect(env.source.deleteCalls.isEmpty)
    }

    @Test func adapterFreeSpaceReadsVolumeAndNeverCreatesRoot() throws {
        let env = PhotoEnv([])
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [:], stashDirectory: env.root.appending(path: "stash"))
        #expect(try adapter.operations.freeSpace(env.root) > 0)
        let gone = env.root.appending(path: "new-archive")
        #expect(throws: PipelineError.archiveRootUnavailable(gone.path)) { try adapter.operations.freeSpace(gone) }
        #expect(!FileManager.default.fileExists(atPath: gone.path))
    }

    @Test func attachmentPlacementFailureRescuesAttachmentAndNotesWhere() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        let stash = env.root.appending(path: "stash")
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [p.0.key.description: p.0], stashDirectory: stash)
        let item = deletable(p.0, archiveRoot: env.root)
        let tmp = env.root.appending(path: "tmp/x.HEIC")
        try FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await adapter.operations.download(item, tmp)
        #expect(env.text(tmp) == "MAIN")
        // Копия «лежит» в несуществующей папке — спутник поставить некуда.
        let entry = try env.journal.insert(.fixture(
            identifier: item.identifier, copyPath: env.root.appending(path: "gone/IMG_0001.HEIC").path,
            outcome: .pendingRecentlyDeleted, note: "был"))
        let rescue = env.root.appending(path: "rescue")
        let rescued = try #require(adapter.placeAttachments(
            journal: env.journal, afterID: 0, rescueDirectory: rescue))
        #expect(rescued == rescue)
        // Спутник не потерян: он в папке спасения.
        let files = try FileManager.default.subpathsOfDirectory(atPath: rescue.path)
        let aae = try #require(files.first { $0.hasSuffix("IMG_0001.AAE") })
        #expect(env.text(rescue.appending(path: aae)) == "EDIT")
        let saved = try #require(try env.journal.all().first { $0.id == entry.id })
        #expect(saved.outcome == .pendingRecentlyDeleted)
        #expect(saved.note?.hasPrefix("был; спутники не перенесены: ") == true)
        #expect(saved.note?.contains(rescue.path) == true)
        #expect(!FileManager.default.fileExists(atPath: stash.path))
    }

    @Test func attachmentPlacementAndRescueFailureKeepsStash() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        let stash = env.root.appending(path: "stash")
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [p.0.key.description: p.0], stashDirectory: stash)
        let item = deletable(p.0, archiveRoot: env.root)
        let tmp = env.root.appending(path: "tmp/x.HEIC")
        try FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await adapter.operations.download(item, tmp)
        let entry = try env.journal.insert(.fixture(
            identifier: item.identifier, copyPath: env.root.appending(path: "gone/IMG_0001.HEIC").path,
            outcome: .pendingRecentlyDeleted))
        // Папку спасения создать нельзя: на её месте — обычный файл.
        let blocked = env.root.appending(path: "blocked")
        try Data("x".utf8).write(to: blocked)
        let rescued = adapter.placeAttachments(
            journal: env.journal, afterID: 0, rescueDirectory: blocked.appending(path: "r"))
        #expect(rescued == stash)
        let files = try FileManager.default.subpathsOfDirectory(atPath: stash.path)
        let aae = try #require(files.first { $0.hasSuffix("IMG_0001.AAE") })
        #expect(env.text(stash.appending(path: aae)) == "EDIT")
        let saved = try #require(try env.journal.all().first { $0.id == entry.id })
        #expect(saved.note?.contains(stash.path) == true)
    }

    @Test func deletedPhotoAttachmentSurvivesPlacementFailureEndToEnd() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let calls = Mutex(0)
        let copyDir = Mutex<URL?>(nil)
        // Перед раскладкой спутников папку копии убрали (например, пользователь в Finder).
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]], readEntries: { journal in
            let n = calls.withLock { $0 += 1; return $0 }
            if n > 1, let dir = copyDir.withLock({ $0 }) { try? FileManager.default.removeItem(at: dir) }
            return try journal.all()
        })
        copyDir.withLock { $0 = env.archived(p.0).deletingLastPathComponent() }
        let r = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == [p.0.key.description])
        #expect(env.source.remaining.isEmpty)
        let rescued = try #require(r.unplacedAttachments)
        #expect(rescued.path.contains("/Фото/_спутники/"))
        let files = try FileManager.default.subpathsOfDirectory(atPath: rescued.path)
        let aae = try #require(files.first { $0.hasSuffix("IMG_0001.AAE") })
        #expect(env.text(rescued.appending(path: aae)) == "EDIT")
        #expect(!FileManager.default.fileExists(atPath: env.root.appending(path: ".wipewipe-attachments").path))
    }

    // MARK: - Быстрая сверка выгрузки

    @Test func exportReadsSamplesInsteadOfWholeFile() async throws {
        // В DCIM другое содержимое: полный SHA-256 не сошёлся бы, но он и не нужен.
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], dcimOverride: ["/DCIM/100APPLE/IMG_0001.HEIC": "XXXX"])
        let r = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.exportedOnly.count == 1 && r.sizeOnly.isEmpty)
        #expect(env.source.reads == 1)
    }

    @Test func exportWorksWithoutDCIMPath() async throws {
        let p = photo("IMG_0005.HEIC", "MAIN", dcim: false)
        let env = PhotoEnv([p])
        let r = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.exportedOnly.count == 1 && r.sizeOnly.isEmpty)
        #expect(env.text(env.archived(p.0)) == "MAIN")
    }

    @Test func unreadableSamplesWithoutDCIMPathAreNoted() async throws {
        let p = photo("IMG_0005.HEIC", "MAIN", dcim: false)
        let env = PhotoEnv([p])
        env.source.readError = DeviceError.service("не умею")
        let r = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.sizeOnly == [p.0.key.description])
        #expect(try env.journal.all().first?.note == "сверен только размер")
        #expect(env.text(env.archived(p.0)) == "MAIN")
    }

    @Test func unreadableSamplesFallBackToFullHash() async throws {
        let good = photo("A.HEIC", "GOOD"), bad = photo("B.HEIC", "BADD")
        let env = PhotoEnv([good, bad], dcimOverride: ["/DCIM/100APPLE/B.HEIC": "XXXX"])
        env.source.readError = DeviceError.service("не умею")
        let r = try await env.ops.export([good.0, bad.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.exportedOnly == [good.0.key.description] && r.sizeOnly.isEmpty)
        #expect(r.failedVerification == [bad.0.key.description])
    }

    @Test func mismatchedSampleIsNotSaved() async throws {
        let p = photo("IMG_0005.HEIC", "MAIN", dcim: false)
        let env = PhotoEnv([p])
        env.source.readOverride = ["IMG_0005.HEIC": Data("MAIX".utf8)]
        let r = try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        #expect(r.failedVerification == [p.0.key.description])
        #expect(env.archiveFiles().isEmpty)
    }

    @Test func disconnectStopsExportAndKeepsReadyCopies() async throws {
        let p = photo("A.HEIC", "AAA")
        let env = PhotoEnv([p])
        env.source.readError = DeviceError.disconnected
        await #expect(throws: DeviceError.disconnected) {
            try await env.ops.export([p.0], catalog: env.catalog, archiveRoot: env.root)
        }
        #expect(env.archiveFiles().isEmpty)
    }

    // MARK: - Review r1

    @Test func deleteWithCopyPlacesAttachmentNextToCopy() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        let r = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == [p.0.key.description])
        #expect(r.unplacedAttachments == nil)
        let main = env.archived(p.0)
        #expect(env.text(main) == "MAIN")
        #expect(env.text(main.deletingLastPathComponent().appending(path: "IMG_0001.AAE")) == "EDIT")
        #expect(env.source.remaining.isEmpty)
        #expect(!env.hiddenLeftovers)
    }

    @Test func journalReadFailureKeepsAttachmentsAndReportsWhere() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let calls = Mutex(0)
        // Первое чтение (до конвейера) проходит, второе (раскладка спутников) — сбой.
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]], readEntries: { journal in
            let n = calls.withLock { $0 += 1; return $0 }
            if n > 1 { throw DeviceError.service("журнал не читается") }
            return try journal.all()
        })
        let r = try await env.ops.delete([p.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == [p.0.key.description])
        let rescued = try #require(r.unplacedAttachments)
        #expect(rescued.path.contains("/Фото/_спутники/"))
        let files = try FileManager.default.subpathsOfDirectory(atPath: rescued.path)
        let aae = try #require(files.first { $0.hasSuffix("IMG_0001.AAE") })
        #expect(env.text(rescued.appending(path: aae)) == "EDIT")
    }

    @Test func adapterKeepsStashInPlaceWhenRescueFails() async throws {
        let p = photo("IMG_0001.HEIC", "MAIN")
        let env = PhotoEnv([p], attachments: [p.0.key: ["IMG_0001.AAE": "EDIT"]])
        let stash = env.root.appending(path: "stash")
        let adapter = PhotoDeleteAdapter(
            source: env.source, media: env.media, itemsByID: [p.0.key.description: p.0], stashDirectory: stash)
        let tmp = env.root.appending(path: "tmp/x.HEIC")
        try FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await adapter.operations.download(deletable(p.0, archiveRoot: env.root), tmp)
        // Папку спасения создать нельзя: на её месте — обычный файл.
        let blocked = env.root.appending(path: "blocked")
        try Data("x".utf8).write(to: blocked)
        let rescued = adapter.placeAttachments(
            journal: env.journal, afterID: 0, rescueDirectory: blocked.appending(path: "r"),
            readEntries: { throw DeviceError.service("журнал не читается") })
        #expect(rescued == stash)
        let files = try FileManager.default.subpathsOfDirectory(atPath: stash.path)
        #expect(files.contains { $0.hasSuffix("IMG_0001.AAE") })
    }

    @Test func stashFailureFailsItemAndKeepsItOnPhone() async throws {
        let a = photo("IMG_0001.HEIC", "AAA"), b = photo("IMG_0002.HEIC", "BBB")
        let env = PhotoEnv([a, b], attachments: [a.0.key: ["IMG_0001.AAE": "EDIT"]])
        // Тайник создать нельзя: на месте `.wipewipe-attachments` — обычный файл.
        try Data("x".utf8).write(to: env.root.appending(path: ".wipewipe-attachments"))
        let r = try await env.ops.delete([a.0, b.0], catalog: env.catalog, keepCopy: true, archiveRoot: env.root)
        #expect(r.failed == [a.0.key.description])
        #expect(r.deleted == [b.0.key.description])
        #expect(env.source.remaining == ["IMG_0001.HEIC"])
    }
}
