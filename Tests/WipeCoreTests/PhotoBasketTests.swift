import Foundation
import Testing

@testable import WipeCore

struct PhotoBasketTests {
    private static let a = PhotoKey.fixture("a"), b = PhotoKey.fixture("b"), c = PhotoKey.fixture("c")

    private static func group(_ kind: FindingKind, _ members: [PhotoKey], keep: PhotoKey?) -> FindingGroup {
        FindingGroup(id: "\(kind.rawValue):x", kind: kind, members: members, keep: keep, suggestedDeleteBytes: 0)
    }

    @Test func suggestionsOnlyForDuplicatesAndSimilar() {
        #expect(Self.group(.duplicates, [Self.a, Self.b, Self.c], keep: Self.a).suggestedForDeletion == [Self.b, Self.c])
        #expect(Self.group(.similar, [Self.b, Self.a], keep: Self.a).suggestedForDeletion == [Self.b])
        for kind in [FindingKind.blurry, .screenshots, .utility, .largeVideos] {
            #expect(Self.group(kind, [Self.a, Self.b], keep: nil).suggestedForDeletion.isEmpty)
        }
    }

    @Test func toggleAddsAndRemoves() {
        var basket = PhotoBasket()
        basket.toggle(Self.a)
        basket.toggle(Self.b)
        basket.toggle(Self.a)
        #expect(basket.keys == [Self.b])
    }

    @Test func addAndClear() {
        var basket = PhotoBasket()
        basket.add([Self.a, Self.b])
        #expect(basket.keys == [Self.a, Self.b])
        basket.clear()
        #expect(basket.keys.isEmpty)
    }

    @Test func suggestMarksNonKeepMembers() {
        var basket = PhotoBasket()
        basket.suggest([Self.group(.duplicates, [Self.a, Self.b, Self.c], keep: Self.a)])
        #expect(basket.keys == [Self.b, Self.c])
    }

    @Test func suggestDoesNotRemarkWhatUserUnmarkedOrCleared() {
        var basket = PhotoBasket()
        let g = Self.group(.similar, [Self.a, Self.b, Self.c], keep: Self.a)
        basket.suggest([g])
        basket.toggle(Self.b)
        basket.suggest([g])
        #expect(basket.keys == [Self.c])
        basket.clear()
        basket.suggest([g])
        #expect(basket.keys.isEmpty)
    }

    @Test func suggestMarksOnlyNewMembersOfAGrownGroup() {
        var basket = PhotoBasket()
        basket.suggest([Self.group(.similar, [Self.a, Self.b], keep: Self.a)])
        basket.toggle(Self.b)
        basket.suggest([Self.group(.similar, [Self.a, Self.b, Self.c], keep: Self.a)])
        #expect(basket.keys == [Self.c])
    }

    @Test func retainDropsKeysMissingFromCatalog() {
        var basket = PhotoBasket()
        basket.add([Self.a, Self.b])
        basket.retain(present: [Self.b, Self.c])
        #expect(basket.keys == [Self.b])
    }

    @Test func itemsExpandLivePhotoPairsAndCountBytes() {
        let still = PhotoItem.fixture(name: "live.HEIC", size: 1_000, group: "g", kind: .livePhoto)
        let video = PhotoItem.fixture(
            name: "live.MOV", size: 3_000, uti: "com.apple.quicktime-movie", group: "g", kind: .livePhoto)
        let other = PhotoItem.fixture(name: "x.HEIC", size: 500)
        let catalog = [still, video, other]
        var basket = PhotoBasket()
        basket.add([still.key, PhotoKey.fixture("gone")])
        #expect(basket.items(in: catalog) == [still, video])
        #expect(basket.bytes(in: catalog) == 4_000)
    }
}
