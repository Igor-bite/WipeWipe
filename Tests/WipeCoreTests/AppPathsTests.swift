import Foundation
import Testing
@testable import WipeCore

@Test func appPathsCreatesDirectories() throws {
    let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let support = try AppPaths.applicationSupport(base: tmp)
    #expect(support.lastPathComponent == "WipeWipe")
    #expect(FileManager.default.fileExists(atPath: support.path))
}

@Test func analysisCacheCreatesNestedDirectory() throws {
    let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cache = try AppPaths.analysisCache(base: tmp)
    #expect(cache.lastPathComponent == "analysis")
    #expect(cache.deletingLastPathComponent().lastPathComponent == "WipeWipe")
    #expect(FileManager.default.fileExists(atPath: cache.path))
}
