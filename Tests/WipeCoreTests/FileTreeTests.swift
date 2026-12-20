import Foundation
import Testing
@testable import WipeCore

@Suite struct FileTreeTests {
    @Test func treeAggregatesAndSorts() {
        let e = [RemoteEntry(path: "/Documents/a", isDirectory: true, size: 0),
                 RemoteEntry(path: "/Documents/a/x.bin", isDirectory: false, size: 5),
                 RemoteEntry(path: "/Documents/a/y.bin", isDirectory: false, size: 7),
                 RemoteEntry(path: "/Documents/z.pdf", isDirectory: false, size: 20)]
        let t = FileTree.build(e)
        #expect(t.map(\.name) == ["z.pdf", "a"]); #expect(t[1].size == 12); #expect(t[1].children?.first?.name == "y.bin")
        #expect(Set(FileTree.files(under: [t[1]]).map(\.name)) == ["x.bin", "y.bin"])
    }

    @Test func unicodeAndSpacesInPaths() {
        let t = FileTree.build([RemoteEntry(path: "/Documents/Мои файлы/отчёт 1.pdf", isDirectory: false, size: 1)])
        #expect(t.first?.name == "Мои файлы"); #expect(t.first?.children?.first?.name == "отчёт 1.pdf")
    }

    @Test func filesAreDedupedAndStable() {
        let t = FileTree.build([
            RemoteEntry(path: "/Documents/d/b.bin", isDirectory: false, size: 1),
            RemoteEntry(path: "/Documents/d/a.bin", isDirectory: false, size: 2),
            RemoteEntry(path: "/Documents/c.bin", isDirectory: false, size: 3)])
        let dir = t.first { $0.name == "d" }!
        let file = dir.children!.first!
        let files = FileTree.files(under: [dir, file, t.first { $0.name == "c.bin" }!, dir])
        #expect(files.map(\.path) == ["/Documents/d/a.bin", "/Documents/d/b.bin", "/Documents/c.bin"])
    }

    @Test func emptyFolderHasNoFiles() {
        let t = FileTree.build([RemoteEntry(path: "/Documents/empty", isDirectory: true, size: 0)])
        #expect(t.count == 1); #expect(FileTree.files(under: t).isEmpty)
    }

    @Test func loaderListsRecursively() async throws {
        let fs = FakeRemoteFS(files: ["/Documents/a/b/c.bin": Data("123".utf8), "/Documents/z": Data("1".utf8)])
        let entries = try await FileTreeLoader.load(fs)
        #expect(Set(entries.filter { !$0.isDirectory }.map(\.path)) == ["/Documents/a/b/c.bin", "/Documents/z"])
        #expect(FileTree.build(entries).first?.name == "a")
    }

    @Test func loaderStopsAtDepthCap() async {
        let deep = (0..<40).map { "d\($0)" }.joined(separator: "/")
        let fs = FakeRemoteFS(files: ["/Documents/\(deep)/f.bin": Data("1".utf8)])
        await #expect(throws: FileTreeError.self) { _ = try await FileTreeLoader.load(fs) }
    }
}

@Suite struct AppFileTreeStateTests {
    private let node = FileNode(path: "/Documents/a", name: "a", isDirectory: false, size: 1, children: nil)
    private func after(_ r: Result<[FileNode], any Error>, _ prev: AppFileTreeState?) -> AppFileTreeState? {
        AppFileTreeState.after(load: r, previous: prev) { "\($0)" }
    }

    @Test func cancellationKeepsLoadedTree() {
        #expect(after(.failure(CancellationError()), .loaded([node])) == .loaded([node]))
    }

    @Test func cancellationOfFirstLoadResetsToNil() {
        #expect(after(.failure(CancellationError()), .loading) == nil)
        #expect(after(.failure(CancellationError()), nil) == nil)
    }

    @Test func errorAndSuccess() {
        #expect(after(.failure(FileTreeError.tooDeep(path: "x")), .loaded([node])) != .loaded([node]))
        #expect(after(.success([node]), .loading) == .loaded([node]))
    }
}
