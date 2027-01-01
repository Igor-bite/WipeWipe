import Foundation
import Synchronization
import Testing
@testable import WipeCore

struct SafeDeletePipelineTests {
    // MARK: - Brief

    @Test func pipelineDeletesOnlyVerified() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], remoteOverride: ["b": "XXX"])   // фейковый телефон
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == ["a"]); #expect(r.failedVerification == ["b"])
        #expect(env.phone.remaining == ["b"])
        #expect(try env.journal.all().first { $0.identifier == "a" }?.outcome == .freed)
    }

    @Test func pipelineRefusesWhenNoSpace() async {
        let env = PipelineEnv(items: ["a": "AAA"], freeSpace: 1)
        await #expect(throws: PipelineError.self) { try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root) }
        #expect(env.phone.remaining == ["a"]); #expect(env.phone.downloads == 0)
    }

    @Test func pipelineCopyFailureKeepsItem() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], downloadFails: ["a"])
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.failed == ["a"]); #expect(r.deleted == ["b"]); #expect(env.phone.remaining == ["a"])
    }

    @Test func pipelineDisconnectMidDelete() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], deleteReturnsThenThrows: ["a"])  // удалил a, потом обрыв
        await #expect(throws: (any Error).self) { try await env.pipeline.delete(env.items, keepCopy: false, archiveRoot: env.root) }
        let byID = Dictionary(uniqueKeysWithValues: try env.journal.all().map { ($0.identifier, $0.outcome) })
        #expect(byID["b"] == .failed); #expect(byID["a"] == .freed)
    }

    @Test func pipelineSkipsAlreadyArchived() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(env.filesInArchive().count == 1)
    }

    @Test func pipelineGroupAtomicity() async throws {
        let env = PipelineEnv(items: ["p": "PPP", "v": "VVV"], groups: ["p": "G", "v": "G"], remoteOverride: ["v": "XXX"])
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted.isEmpty); #expect(env.phone.remaining == ["p", "v"])
    }

    @Test func pipelinePendingOutcome() async throws {
        let env = PipelineEnv(items: ["a": "AAA"], deletionOutcome: .pendingRecentlyDeleted)
        _ = try await env.pipeline.delete(env.items, keepCopy: false, archiveRoot: env.root)
        #expect(try env.journal.totals().pending == 3)
    }

    // MARK: - Controller rulings

    @Test func groupAtomicityReportsVerifiedMembersAsExportedOnly() async throws {
        let env = PipelineEnv(items: ["p": "PPP", "v": "VVV"], groups: ["p": "G", "v": "G"], remoteOverride: ["v": "XXX"])
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.exportedOnly == ["p"]); #expect(r.failedVerification == ["v"])
        #expect(env.phone.deleteCalls.isEmpty)
        #expect(try env.outcomes() == ["p": .exportedOnly, "v": .failedVerification])
        #expect(FileManager.default.fileExists(atPath: env.items[0].archiveURL.path))
    }

    @Test func groupIsDeletedInSingleCall() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "p": "PPP", "v": "VVV"], groups: ["p": "G", "v": "G"])
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(env.phone.deleteCalls == [["a"], ["p", "v"]])
        #expect(r.deleted == ["a", "p", "v"])
        #expect(try env.outcomes() == ["a": .freed, "p": .freed, "v": .freed])
    }

    @Test func groupMemberNotReturnedByDeleteIsFailed() async throws {
        let env = PipelineEnv(items: ["p": "PPP", "v": "VVV"], groups: ["p": "G", "v": "G"])
        // v будет «удалён» снаружи заранее, поэтому фейк его не вернёт.
        _ = try await env.phone.delete([env.items[1]])
        let r = try await env.pipeline.delete(env.items, keepCopy: false, archiveRoot: env.root)
        #expect(r.deleted == ["p"]); #expect(r.failed == ["v"])
        #expect(try env.outcomes() == ["p": .freed, "v": .failed])
    }

    @Test func disconnectMarksRestInterrupted() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB", "c": "CCC"], deleteReturnsThenThrows: ["a"])
        await #expect(throws: DeviceError.disconnected) {
            try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        }
        let rows = try env.journal.all()
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.identifier, $0) })
        #expect(byID["a"]?.outcome == .freed)
        #expect(byID["b"]?.outcome == .failed)
        #expect(byID["c"]?.outcome == .failed); #expect(byID["c"]?.note == "прервано")
        #expect(env.phone.deleteCalls == [["a"], ["b"]])
        #expect(!rows.contains { $0.outcome == .deleting })
        #expect(env.tempLeftovers().isEmpty)
    }

    @Test func exportJournalsCopiesWithoutDeleting() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], remoteOverride: ["b": "XXX"])
        let r = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(r.exportedOnly == ["a"]); #expect(r.failedVerification == ["b"]); #expect(r.deleted.isEmpty)
        #expect(env.phone.remaining == ["a", "b"]); #expect(env.phone.deleteCalls.isEmpty)
        let a = try #require(try env.journal.all().first { $0.identifier == "a" })
        #expect(a.outcome == .exportedOnly)
        #expect(a.copyPath == env.items[0].archiveURL.path)
        #expect(a.sha256 == sha("AAA"))
        #expect(try Data(contentsOf: env.items[0].archiveURL) == Data("AAA".utf8))
    }

    @Test func exportRefusesWhenNoSpace() async {
        let env = PipelineEnv(items: ["a": "AAA"], freeSpace: 3)   // нужно ⌈3 × 1.05⌉ = 4
        await #expect(throws: PipelineError.insufficientSpace(needed: 4, available: 3)) {
            try await env.pipeline.export(env.items, archiveRoot: env.root)
        }
        #expect(env.phone.downloads == 0)
    }

    @Test func freeSpaceNeedsFivePercentMargin() async throws {
        let env = PipelineEnv(items: ["a": String(repeating: "A", count: 100)], freeSpace: 104)
        await #expect(throws: PipelineError.insufficientSpace(needed: 105, available: 104)) {
            try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        }
        let ok = PipelineEnv(items: ["a": String(repeating: "A", count: 100)], freeSpace: 105)
        let r = try await ok.pipeline.delete(ok.items, keepCopy: true, archiveRoot: ok.root)
        #expect(r.deleted == ["a"])
    }

    @Test func keepCopyFalseSkipsSpaceCheckAndDownloads() async throws {
        let env = PipelineEnv(items: ["a": "AAA"], freeSpace: 0)
        let r = try await env.pipeline.delete(env.items, keepCopy: false, archiveRoot: env.root)
        #expect(r.deleted == ["a"]); #expect(env.phone.downloads == 0); #expect(env.filesInArchive().isEmpty)
    }

    @Test func sizeMismatchFailsVerification() async throws {
        let env = PipelineEnv(items: ["a": "AAA"], bytesOverride: ["a": 4])
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.failedVerification == ["a"]); #expect(env.phone.remaining == ["a"])
        #expect(try env.outcomes() == ["a": .failedVerification])
    }

    @Test func dedupRecopiesWhenRecordedPathMissing() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let gone = env.root.appending(path: "gone.HEIC").path
        try env.journal.recordArchived(sha256: sha("AAA"), path: gone)
        let r = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(r.exportedOnly == ["a"])
        let dest = env.items[0].archiveURL.path
        #expect(env.filesInArchive().map(\.lastPathComponent) == ["a.HEIC"])
        #expect(try env.journal.archivedPath(sha256: sha("AAA")) == dest)
        #expect(try env.journal.all().first?.copyPath == dest)
    }

    @Test func dedupReusesExistingCopy() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == ["a"]); #expect(env.filesInArchive().count == 1)
        #expect(try env.journal.all().allSatisfy { $0.copyPath == env.items[0].archiveURL.path })
    }

    @Test func neverOverwritesExistingArchiveFile() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let dest = env.items[0].archiveURL
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("OLD".utf8).write(to: dest)
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(try Data(contentsOf: dest) == Data("OLD".utf8))
        let second = dest.deletingLastPathComponent().appending(path: "a (2).HEIC")
        #expect(try Data(contentsOf: second) == Data("AAA".utf8))
        #expect(try env.journal.archivedPath(sha256: sha("AAA")) == second.path)
    }

    @Test func tempDirRemovedAfterRuns() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], remoteOverride: ["b": "XXX"])
        _ = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(env.tempLeftovers().isEmpty)
        let failing = PipelineEnv(items: ["a": "AAA", "b": "BBB"], deleteReturnsThenThrows: ["a"])
        await #expect(throws: (any Error).self) {
            try await failing.pipeline.delete(failing.items, keepCopy: true, archiveRoot: failing.root)
        }
        #expect(failing.tempLeftovers().isEmpty)
    }

    @Test func reportKeepsInputOrder() async throws {
        let env = PipelineEnv(items: ["c": "CCC", "a": "AAA", "b": "BBB"])
        let reversed = Array(env.items.reversed())   // c, b, a
        let r = try await env.pipeline.delete(reversed, keepCopy: false, archiveRoot: env.root)
        #expect(r.deleted == ["c", "b", "a"])
    }

    @Test func cancellationDuringDeleteLeavesNoDeletingRows() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], cancelDuringDelete: ["a"])
        let task = Task { try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root) }
        await #expect(throws: CancellationError.self) { try await task.value }
        let rows = try env.journal.all()
        #expect(!rows.contains { $0.outcome == .deleting })
        let a = try #require(rows.first { $0.identifier == "a" })
        #expect(a.outcome == .failed); #expect(a.note == "отменено")
        #expect(env.phone.remaining == ["a", "b"])
        #expect(env.tempLeftovers().isEmpty)
    }

    @Test func cancellationBetweenItemsStopsBeforeDeleting() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], cancelAfterDownload: ["a"])
        let task = Task { try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root) }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(env.phone.remaining == ["a", "b"]); #expect(env.phone.downloads == 1)
        #expect(env.phone.deleteCalls.isEmpty)
        #expect(try env.outcomes() == ["a": .exportedOnly])   // копия a уже в архиве
        #expect(try env.journal.all().first?.note == "отменено")
        #expect(env.tempLeftovers().isEmpty)
    }

    // MARK: - Review r1

    @Test func duplicateInputIsProcessedOnce() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let r = try await env.pipeline.delete(env.items + env.items, keepCopy: true, archiveRoot: env.root)
        #expect(env.phone.deleteCalls == [["a"]])
        #expect(r == PipelineReport(deleted: ["a"]))
        #expect(try env.journal.all().count == 1)
        #expect(env.phone.downloads == 1)
    }

    @Test func duplicateWithDifferentBytesFirstOccurrenceWins() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let good = env.items[0]
        let wrong = DeletableItem(
            kind: good.kind, identifier: good.identifier, name: good.name, bytes: 4, groupID: nil,
            archiveURL: good.archiveURL)
        let r = try await env.pipeline.delete([wrong, good], keepCopy: true, archiveRoot: env.root)
        #expect(r == PipelineReport(failedVerification: ["a"]))
        #expect(env.phone.deleteCalls.isEmpty); #expect(env.phone.remaining == ["a"])
        #expect(try env.journal.all().count == 1)
    }

    @Test func remoteSHAFailureIsFailedVerification() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB"], remoteMissing: ["a"])   // нет в DCIM
        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.failedVerification == ["a"]); #expect(r.deleted == ["b"])
        #expect(env.phone.remaining == ["a"])
        #expect(try env.outcomes() == ["a": .failedVerification, "b": .freed])
    }

    @Test func reuseRejectsCopyModifiedInPlace() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        let old = env.items[0].archiveURL
        try Data("ZZZ".utf8).write(to: old)   // тот же размер, другое содержимое
        let fresh = old.deletingLastPathComponent().appending(path: "a (2).HEIC")
        let freshExistedAtDelete = Box()
        env.phone.onDelete = { _ in freshExistedAtDelete.set(FileManager.default.fileExists(atPath: fresh.path)) }

        let r = try await env.pipeline.delete(env.items, keepCopy: true, archiveRoot: env.root)
        #expect(r.deleted == ["a"])
        #expect(freshExistedAtDelete.value == true)
        #expect(try Data(contentsOf: old) == Data("ZZZ".utf8))
        #expect(try Data(contentsOf: fresh) == Data("AAA".utf8))
        #expect(try env.journal.archivedPath(sha256: sha("AAA")) == fresh.path)
        let row = try #require(try env.journal.all().first { $0.outcome == .freed })
        #expect(row.copyPath == fresh.path)
    }

    @Test func reuseRejectsCopyWithWrongSize() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        let old = env.items[0].archiveURL
        try Data("AAAA".utf8).write(to: old)
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        let fresh = old.deletingLastPathComponent().appending(path: "a (2).HEIC")
        #expect(try Data(contentsOf: old) == Data("AAAA".utf8))
        #expect(try env.journal.archivedPath(sha256: sha("AAA")) == fresh.path)
    }

    @Test func reuseRejectsDirectoryAtRecordedPath() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let dir = env.root.appending(path: "dir.HEIC")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try env.journal.recordArchived(sha256: sha("AAA"), path: dir.path)
        let r = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(r.exportedOnly == ["a"])
        #expect(try env.journal.archivedPath(sha256: sha("AAA")) == env.items[0].archiveURL.path)
        #expect(try Data(contentsOf: env.items[0].archiveURL) == Data("AAA".utf8))
    }

    @Test func tempParentRemovedOnlyWhenEmpty() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        let tmp = env.root.appending(path: ".wipewipe-tmp")
        #expect(!FileManager.default.fileExists(atPath: tmp.path))
        let other = tmp.appending(path: "other-run")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    // MARK: - Выгрузка на другой диск

    @Test func freeSpaceFallsBackWhenImportantIsZeroOrMissing() {
        #expect(usableFreeSpace(important: 0, plain: 500) == 500)   // exFAT
        #expect(usableFreeSpace(important: nil, plain: 500) == 500)  // сетевой диск
        #expect(usableFreeSpace(important: 900, plain: 500) == 900)
        #expect(usableFreeSpace(important: 0, plain: nil) == nil)
    }

    @Test func copyInAnotherArchiveDoesNotCount() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        let elsewhere = tmpDir().appending(path: "a.HEIC")
        try Data("AAA".utf8).write(to: elsewhere)
        try env.journal.recordArchived(sha256: sha("AAA"), path: elsewhere.path)
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root)
        #expect(env.filesInArchive().count == 1)
    }

    @Test func missingArchiveRootStopsAndIsNotCreated() async throws {
        let env = PipelineEnv(items: ["a": "AAA"])
        try FileManager.default.removeItem(at: env.root)
        await #expect(throws: PipelineError.archiveRootUnavailable(env.root.path)) {
            try await env.pipeline.export(env.items, archiveRoot: env.root)
        }
        #expect(!FileManager.default.fileExists(atPath: env.root.path))
        #expect(env.phone.downloads == 0)
    }

    @Test func exportStopsOnDisconnectInsteadOfFailingEveryItem() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBB", "c": "CCC"], downloadFails: ["b", "c"])
        await #expect(throws: DeviceError.disconnected) {
            try await env.pipeline.export(env.items, archiveRoot: env.root)
        }
        #expect(env.phone.downloads == 2)
        #expect(try env.outcomes() == ["a": .exportedOnly])
        #expect(env.tempLeftovers().isEmpty)
    }

    @Test func progressReachesTotals() async throws {
        let env = PipelineEnv(items: ["a": "AAA", "b": "BBBB"])
        let seen = Mutex<[PipelineProgress]>([])
        _ = try await env.pipeline.export(env.items, archiveRoot: env.root) { p in seen.withLock { $0.append(p) } }
        let all = seen.withLock { $0 }
        #expect(all.map(\.done) == [0, 1, 2])
        #expect(all.last?.bytesDone == 7 && all.last?.bytesTotal == 7)
        #expect(all.last?.copiedID == "b")
        #expect(all.last?.copiedPath == env.items[1].archiveURL.path)
    }

    private func sha(_ s: String) -> String {
        let h = Hashing.Streaming()
        h.update(Data(s.utf8))
        return h.finalize()
    }
}

/// Потокобезопасная ячейка для наблюдений из фейков.
final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Bool?
    var value: Bool? { lock.withLock { _value } }
    func set(_ v: Bool) { lock.withLock { _value = v } }
}
