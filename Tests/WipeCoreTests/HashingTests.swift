import Foundation
import Testing
@testable import WipeCore

@Test func sha256OfKnownFile() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "abc-\(UUID().uuidString).txt")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("abc".utf8).write(to: url)
    #expect(try Hashing.sha256(fileAt: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    let s = Hashing.Streaming(); s.update(Data("a".utf8)); s.update(Data("bc".utf8))
    #expect(s.finalize() == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}
