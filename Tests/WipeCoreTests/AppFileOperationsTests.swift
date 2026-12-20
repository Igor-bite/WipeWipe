import Foundation
import Testing
@testable import WipeCore

@Suite struct AppFileOperationsTests {
    private let bundle = "com.example.app"

    private func env(_ files: [String: String]) -> (fs: FakeRemoteFS, root: URL, journal: JournalStore, ops: AppFileOperations) {
        let fs = FakeRemoteFS(files: files.mapValues { Data($0.utf8) })
        let journal = try! JournalStore.inMemory()
        return (fs, tmpDir(), journal, AppFileOperations(fs: fs, bundleID: bundle, journal: journal))
    }

    private func nodes(_ fs: FakeRemoteFS) async throws -> [FileNode] {
        FileTree.build(try await FileTreeLoader.load(fs))
    }

    @Test func exportPlacesFilesUnderBundleFolder() async throws {
        let e = env(["/Documents/a/x.bin": "xx", "/Documents/y.txt": "y"])
        let tree = try await nodes(e.fs)
        let report = try await e.ops.export(tree, archiveRoot: e.root)
        #expect(report.exportedOnly.count == 2)
        let x = e.root.appending(path: "Файлы/\(bundle)/a/x.bin")
        #expect(try String(contentsOf: x, encoding: .utf8) == "xx")
        #expect(e.fs.removed.isEmpty)
    }

    @Test func keepCopyDeleteRemovesVerifiedFiles() async throws {
        let e = env(["/Documents/a/x.bin": "xx", "/Documents/a/y.bin": "yy", "/Documents/keep.txt": "k"])
        let tree = try await nodes(e.fs)
        let folder = tree.first { $0.name == "a" }!
        let report = try await e.ops.delete([folder], keepCopy: true, archiveRoot: e.root)
        #expect(report.deleted.count == 2)
        #expect(Set(e.fs.paths) == ["/Documents/keep.txt"])
        #expect(FileManager.default.fileExists(atPath: e.root.appending(path: "Файлы/\(bundle)/a/x.bin").path))
        let entries = try e.journal.all()
        #expect(entries.allSatisfy { $0.kind == .appFile && $0.outcome == .freed })
        #expect(entries.contains { $0.identifier == "\(bundle):/Documents/a/x.bin" })
    }

    @Test func fileWithDifferentRemoteSHAIsNotRemoved() async throws {
        let e = env(["/Documents/good.bin": "g", "/Documents/bad.bin": "b"])
        let tree = try await nodes(e.fs)
        var ops = appFileDeleteOperations(fs: e.fs)
        let realSHA = ops.remoteSHA256
        ops.remoteSHA256 = { item in
            item.name == "bad.bin" ? String(repeating: "0", count: 64) : try await realSHA(item)
        }
        let items = FileTree.files(under: tree).map { appFileDeletable($0, bundleID: bundle, archiveRoot: e.root) }
        let report = try await SafeDeletePipeline(journal: e.journal, ops: ops, deletionOutcome: .freed)
            .delete(items, keepCopy: true, archiveRoot: e.root)
        #expect(report.deleted == ["\(bundle):/Documents/good.bin"])
        #expect(report.failedVerification == ["\(bundle):/Documents/bad.bin"])
        #expect(e.fs.paths == ["/Documents/bad.bin"])
    }

    @Test func deleteWithoutCopyNeedsNoArchiveRoot() async throws {
        let e = env(["/Documents/x.bin": "x"])
        let tree = try await nodes(e.fs)
        let report = try await e.ops.delete(tree, keepCopy: false, archiveRoot: nil)
        #expect(report.deleted.count == 1); #expect(e.fs.paths.isEmpty)
    }

    @Test func keepCopyWithoutRootThrows() async throws {
        let e = env(["/Documents/x.bin": "x"])
        let tree = try await nodes(e.fs)
        await #expect(throws: PhotoOperationError.noArchiveRoot) {
            _ = try await e.ops.delete(tree, keepCopy: true, archiveRoot: nil)
        }
        #expect(e.fs.removed.isEmpty)
    }

    @Test func deleteReturnsOnlyRemovedAndThrowsOnlyWhenNoneRemoved() async throws {
        let e = env(["/Documents/x.bin": "x"])
        let ok = appFileDeletable(FileNode(path: "/Documents/x.bin", name: "x.bin", isDirectory: false, size: 1, children: nil),
                                  bundleID: bundle, archiveRoot: e.root)
        let ghostNode = FileNode(path: "/Documents/ghost", name: "ghost", isDirectory: false, size: 1, children: nil)
        let ghost = appFileDeletable(ghostNode, bundleID: bundle, archiveRoot: e.root)
        // FakeRemoteFS.remove не бросает; проверяем контракт на фейке, который бросает для ghost.
        let throwing = ThrowingRemoveFS(base: e.fs, failing: ["/Documents/ghost"])
        let ops2 = appFileDeleteOperations(fs: throwing)
        #expect(try await ops2.delete([ok, ghost]) == [ok.identifier])
        await #expect(throws: (any Error).self) { _ = try await ops2.delete([ghost]) }
    }

    @Test func pipelineOutcomeIsFreed() async throws {
        let e = env(["/Documents/x.bin": "x"])
        _ = try await e.ops.delete(try await nodes(e.fs), keepCopy: false, archiveRoot: nil)
        #expect(try e.journal.all().last?.outcome == .freed)
    }
}

private struct ThrowingRemoveFS: RemoteFileSystem {
    let base: FakeRemoteFS
    let failing: Set<String>
    func list(_ path: String) async throws -> [RemoteEntry] { try await base.list(path) }
    func info(_ path: String) async throws -> RemoteEntry { try await base.info(path) }
    func download(_ path: String, to local: URL) async throws { try await base.download(path, to: local) }
    func sha256(_ path: String) async throws -> String { try await base.sha256(path) }
    func remove(_ path: String) async throws {
        if failing.contains(path) { throw DeviceError.service("nope") }
        try await base.remove(path)
    }
}
