import Foundation
import Testing
@testable import WipeCore

struct AttachmentPlacementTests {
    private func file(_ dir: URL, _ name: String, _ text: String) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func movesAttachmentNextToCopyWithCopyBaseName() throws {
        let root = tmpDir()
        let copy = try file(root.appending(path: "Фото/2023/11"), "IMG_0001.HEIC", "MAIN")
        let aae = try file(root.appending(path: "stash/1"), "IMG_0001.AAE", "EDIT")
        let r = AttachmentPlacement.place([aae], nextTo: copy)
        #expect(r.failures.isEmpty)
        #expect(r.placed == [root.appending(path: "Фото/2023/11/IMG_0001.AAE")])
        #expect(text(root.appending(path: "Фото/2023/11/IMG_0001.AAE")) == "EDIT")
        #expect(!FileManager.default.fileExists(atPath: aae.path))
    }

    @Test func followsUniquedCopyName() throws {
        let root = tmpDir()
        let copy = try file(root, "IMG_0001 (2).HEIC", "MAIN")
        let xmp = try file(root.appending(path: "stash"), "IMG_0001.xmp", "X")
        let r = AttachmentPlacement.place([xmp], nextTo: copy)
        #expect(r.placed == [root.appending(path: "IMG_0001 (2).xmp")])
    }

    @Test func identicalExistingAttachmentIsNotDuplicated() throws {
        let root = tmpDir()
        let copy = try file(root, "IMG_0001.HEIC", "MAIN")
        _ = try file(root, "IMG_0001.AAE", "EDIT")
        let aae = try file(root.appending(path: "stash"), "IMG_0001.AAE", "EDIT")
        let r = AttachmentPlacement.place([aae], nextTo: copy)
        #expect(r.failures.isEmpty)
        #expect(r.placed == [root.appending(path: "IMG_0001.AAE")])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
            == ["IMG_0001.AAE", "IMG_0001.HEIC", "stash"])
    }

    @Test func differentExistingAttachmentGetsFreeName() throws {
        let root = tmpDir()
        let copy = try file(root, "IMG_0001.HEIC", "MAIN")
        _ = try file(root, "IMG_0001.AAE", "OLD")
        let aae = try file(root.appending(path: "stash"), "IMG_0001.AAE", "NEW")
        let r = AttachmentPlacement.place([aae], nextTo: copy)
        #expect(r.placed == [root.appending(path: "IMG_0001 (2).AAE")])
        #expect(text(root.appending(path: "IMG_0001.AAE")) == "OLD")
        #expect(text(root.appending(path: "IMG_0001 (2).AAE")) == "NEW")
    }

    @Test func missingCopyDirectoryIsReportedAsFailure() throws {
        let root = tmpDir()
        let aae = try file(root.appending(path: "stash"), "IMG_0001.AAE", "EDIT")
        let r = AttachmentPlacement.place([aae], nextTo: root.appending(path: "gone/IMG_0001.HEIC"))
        #expect(r.placed.isEmpty)
        #expect(r.failures.count == 1)
        #expect(r.failures[0].contains("IMG_0001.AAE"))
    }
}
