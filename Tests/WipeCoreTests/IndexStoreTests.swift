import Foundation
import Testing

@testable import WipeCore

struct IndexStoreTests {
    @Test func indexMissing() throws {
        let s = try IndexStore.inMemory()
        let k1 = PhotoKey.fixture("1"), k2 = PhotoKey.fixture("2")
        try s.put(k1, .fixture)
        #expect(try s.missing([k1, k2]) == [k2])
    }

    @Test func missingPreservesInputOrder() throws {
        let s = try IndexStore.inMemory()
        let keys = ["d", "a", "c", "b", "e"].map { PhotoKey.fixture($0) }
        try s.put(keys[2], .fixture)
        #expect(try s.missing(keys) == [keys[0], keys[1], keys[3], keys[4]])
    }

    @Test func putTwiceReturnsLatest() throws {
        let s = try IndexStore.inMemory()
        let k = PhotoKey.fixture("1")
        try s.put(k, .fixture(blurVariance: 1))
        try s.put(k, .fixture(blurVariance: 2, isUtility: true))
        #expect(try s.get(k) == .fixture(blurVariance: 2, isUtility: true))
    }

    @Test func getUnknownIsNil() throws {
        #expect(try IndexStore.inMemory().get(.fixture("x")) == nil)
    }

    @Test func persistsOnDisk() throws {
        let url = tmpDir().appending(path: "index.sqlite")
        let k = PhotoKey.fixture("1")
        try IndexStore(url: url).put(k, .fixture)
        #expect(try IndexStore(url: url).get(k) == .fixture)
    }

    @Test func staleVersionIsMissingAndNotReturned() throws {
        let s = try IndexStore.inMemory()
        let k = PhotoKey.fixture("1")
        try s.put(k, .fixture(version: ImagePrimitives.analysisVersion - 1))
        #expect(try s.get(k) == nil)
        #expect(try s.missing([k]) == [k])
    }

    @Test func analysesForKeysSkipsUnknownAndStale() throws {
        let s = try IndexStore.inMemory()
        let k1 = PhotoKey.fixture("1"), k2 = PhotoKey.fixture("2"), k3 = PhotoKey.fixture("3")
        try s.put(k1, .fixture(blurVariance: 1))
        try s.put(k3, .fixture(version: ImagePrimitives.analysisVersion - 1))
        #expect(try s.analyses(for: [k1, k2, k3]) == [k1: .fixture(blurVariance: 1)])
    }

    @Test func legacyJSONWithoutVersionDecodesAsVersionZero() throws {
        let json = #"{"dHash":1,"featurePrint":"AQID","blurVariance":2,"overallScore":0.5,"isUtility":false}"#
        let a = try JSONDecoder().decode(PhotoAnalysis.self, from: Data(json.utf8))
        #expect(a.version == 0)
    }
}
