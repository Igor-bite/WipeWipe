import Foundation
import Testing
@testable import WipeCore

@discardableResult
func writeFile(_ root: URL, _ path: String, _ data: Data) -> URL {
    let url = root.appending(path: path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
    return url
}

struct DiskIndexTests {
    private let root = tmpDir()

    private func names(_ folders: [URL], sizes: Set<Int64> = [3]) throws -> [String] {
        try DiskIndex.build(folders: folders, sizes: sizes, includeImages: false)
            .bySize.values.joined().map(\.url.lastPathComponent).sorted()
    }

    @Test func sampleRangesCoverStartMiddleEnd() {
        #expect(FileSampling.ranges(size: 0).isEmpty)
        #expect(FileSampling.ranges(size: 10) == [0..<10])
        #expect(FileSampling.ranges(size: 196_608) == [0..<196_608])
        #expect(FileSampling.ranges(size: 1_000_000) == [0..<65_536, 467_232..<532_768, 934_464..<1_000_000])
    }

    @Test func lockedPhotosLibraryIsReported() throws {
        writeFile(root, "My.photoslibrary/originals/0/UUID.heic", Data("AAA".utf8))
        let originals = root.appending(path: "My.photoslibrary/originals").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: originals)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: originals) }
        #expect(try DiskIndex.build(folders: [root], sizes: [3], includeImages: false).unreadable == 1)
    }

    @Test func keepsOnlyWantedSizesRecursively() throws {
        writeFile(root, "a.heic", Data("AAA".utf8))
        writeFile(root, "2020/deep/b.heic", Data("BBB".utf8))
        writeFile(root, "c.heic", Data("CCCC".utf8))
        #expect(try names([root]) == ["a.heic", "b.heic"])
    }

    @Test func skipsHiddenLinksAndEmpty() throws {
        let real = writeFile(tmpDir(), "outside.heic", Data("AAA".utf8))
        writeFile(root, "._a.heic", Data("AAA".utf8))
        writeFile(root, ".wipewipe-tmp/x.heic", Data("AAA".utf8))
        writeFile(root, "empty.heic", Data())
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link.heic"), withDestinationURL: real)
        #expect(try names([root], sizes: [0, 3]).isEmpty)
    }

    @Test func photosLibraryGivesOnlyOriginals() throws {
        writeFile(root, "My.photoslibrary/originals/0/UUID.heic", Data("AAA".utf8))
        writeFile(root, "My.photoslibrary/resources/derivatives/thumb.jpeg", Data("AAA".utf8))
        writeFile(root, "Old.photoslibrary/Masters/2015/old.jpg", Data("AAA".utf8))
        #expect(try names([root]) == ["UUID.heic", "old.jpg"])
        #expect(try names([root.appending(path: "My.photoslibrary")]) == ["UUID.heic"])
    }

    @Test func nestedAndRepeatedFoldersCountFilesOnce() throws {
        writeFile(root, "a.heic", Data("AAA".utf8))
        writeFile(root, "in/b.heic", Data("BBB".utf8))
        #expect(try names([root, root.appending(path: "in"), root]) == ["a.heic", "b.heic"])
        #expect(try names([root.appending(path: "in"), root]) == ["a.heic", "b.heic"])
    }

    @Test func missingFolderIsAnError() {
        let gone = root.appending(path: "нет")
        #expect(throws: CompareError.folderUnavailable(gone)) {
            try DiskIndex.build(folders: [root, gone], sizes: [3], includeImages: false)
        }
    }

    @Test func imagesAreCollectedRegardlessOfSize() throws {
        writeFile(root, "a.JPG", Data("12345".utf8))
        writeFile(root, "b.mov", Data("12345".utf8))
        writeFile(root, "notes.txt", Data("12345".utf8))
        let index = try DiskIndex.build(folders: [root], sizes: [], includeImages: true)
        #expect(index.images.map(\.url.lastPathComponent) == ["a.JPG"])
        #expect(index.bySize.isEmpty)
    }

    @Test func unreadableSubfolderIsCountedNotFatal() throws {
        writeFile(root, "a.heic", Data("AAA".utf8))
        writeFile(root, "closed/b.heic", Data("BBB".utf8))
        let closed = root.appending(path: "closed").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
        let index = try DiskIndex.build(folders: [root], sizes: [3], includeImages: false)
        #expect(index.bySize[3]?.count == 1)
        #expect(index.unreadable == 1)
    }
}
