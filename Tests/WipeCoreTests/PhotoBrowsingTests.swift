import Foundation
import Testing
@testable import WipeCore

struct PhotoBrowsingTests {
    private let old = PhotoItem.fixture(name: "A.HEIC", size: 300, created: Date(timeIntervalSince1970: 1_000))
    private let mid = PhotoItem.fixture(name: "B.HEIC", size: 100, created: Date(timeIntervalSince1970: 2_000))
    private let new = PhotoItem.fixture(name: "C.HEIC", size: 200, created: Date(timeIntervalSince1970: 3_000))

    @Test func sortsNewestFirstByDate() {
        #expect(PhotoSortOrder.date.sorted([old, new, mid]).map(\.key.name) == ["C.HEIC", "B.HEIC", "A.HEIC"])
    }

    @Test func sortsLargestFirstBySize() {
        #expect(PhotoSortOrder.size.sorted([mid, new, old]).map(\.key.name) == ["A.HEIC", "C.HEIC", "B.HEIC"])
    }

    @Test func tiesBrokenByName() {
        let x = PhotoItem.fixture(name: "X.HEIC", size: 5), y = PhotoItem.fixture(name: "Y.HEIC", size: 5)
        #expect(PhotoSortOrder.size.sorted([y, x]).map(\.key.name) == ["X.HEIC", "Y.HEIC"])
        #expect(PhotoSortOrder.date.sorted([y, x]).map(\.key.name) == ["X.HEIC", "Y.HEIC"])
    }

    @Test func plainClickSelectsOnlyClicked() {
        #expect(photoSelection(after: old.key, command: false, current: [mid.key, new.key]) == [old.key])
    }

    @Test func commandClickToggles() {
        #expect(photoSelection(after: old.key, command: true, current: [mid.key]) == [mid.key, old.key])
        #expect(photoSelection(after: mid.key, command: true, current: [mid.key, old.key]) == [old.key])
    }
}
