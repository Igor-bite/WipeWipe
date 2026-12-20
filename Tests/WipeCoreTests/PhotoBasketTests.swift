import Foundation
import Testing

@testable import WipeCore

struct PhotoBasketTests {
    private static let a = PhotoKey.fixture("a"), b = PhotoKey.fixture("b"), c = PhotoKey.fixture("c")
    private static let all: Set<FindingKind> = Set(FindingKind.allCases)

    private static func group(_ kind: FindingKind, _ members: [PhotoKey], keep: PhotoKey?) -> FindingGroup {
        FindingGroup(
            id: "\(kind.rawValue):\((keep ?? members[0]).description)", kind: kind, members: members, keep: keep,
            suggestedDeleteBytes: 0)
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

    @Test func applyMarksNonKeepMembersOfShownKindsOnly() {
        var basket = PhotoBasket()
        let dup = Self.group(.duplicates, [Self.a, Self.b], keep: Self.a)
        let sim = Self.group(.similar, [Self.c, PhotoKey.fixture("d")], keep: Self.c)
        basket.apply([dup, sim], suggestFor: [.duplicates])
        #expect(basket.keys == [Self.b])
        basket.apply([dup, sim], suggestFor: [.duplicates, .similar])
        #expect(basket.keys == [Self.b, PhotoKey.fixture("d")])
    }

    @Test func userUnmarkedOrClearedIsNeverRemarked() {
        var basket = PhotoBasket()
        let g = Self.group(.similar, [Self.a, Self.b, Self.c], keep: Self.a)
        basket.apply([g], suggestFor: Self.all)
        basket.toggle(Self.b)
        basket.apply([g], suggestFor: Self.all)
        #expect(basket.keys == [Self.c])
        basket.clear()
        basket.apply([g], suggestFor: Self.all)
        #expect(basket.keys.isEmpty)
        basket.add([Self.b])
        basket.remove([Self.b])
        basket.apply([g], suggestFor: Self.all)
        #expect(basket.keys.isEmpty)
    }

    @Test func newMembersOfAGrownGroupAreMarked() {
        var basket = PhotoBasket()
        basket.apply([Self.group(.similar, [Self.a, Self.b], keep: Self.a)], suggestFor: Self.all)
        basket.toggle(Self.b)
        basket.apply([Self.group(.similar, [Self.a, Self.b, Self.c], keep: Self.a)], suggestFor: Self.all)
        #expect(basket.keys == [Self.c])
    }

    /// Similar {K,P,R} keep K → позже Q — точный дубль K: similar {P,R} keep P, duplicates {K,Q} keep K.
    @Test func keepChangeUnmarksNewKeep() {
        let k = PhotoKey.fixture("K"), p = PhotoKey.fixture("P"), r = PhotoKey.fixture("R"), q = PhotoKey.fixture("Q")
        var basket = PhotoBasket()
        basket.apply([Self.group(.similar, [k, p, r], keep: k)], suggestFor: Self.all)
        #expect(basket.keys == [p, r])
        basket.apply(
            [Self.group(.duplicates, [k, q], keep: k), Self.group(.similar, [p, r], keep: p)], suggestFor: Self.all)
        #expect(basket.keys == [r, q])
    }

    /// {K,X} keep K → позже H лучше K: {H,K} keep H, X выпал из всех групп.
    @Test func autoMarkedMemberFallingOutOfGroupsIsUnmarked() {
        let k = PhotoKey.fixture("K"), x = PhotoKey.fixture("X"), h = PhotoKey.fixture("H")
        var basket = PhotoBasket()
        basket.apply([Self.group(.similar, [k, x], keep: k)], suggestFor: Self.all)
        #expect(basket.keys == [x])
        basket.apply([Self.group(.similar, [h, k], keep: h)], suggestFor: Self.all)
        #expect(basket.keys == [k])
        // Устаревшее снимается и для видов, экран которых не открывали.
        basket.apply([], suggestFor: [])
        #expect(basket.keys.isEmpty)
    }

    @Test func userMarkedIsPreservedEvenWhenItBecomesKeep() {
        let k = PhotoKey.fixture("K"), x = PhotoKey.fixture("X"), h = PhotoKey.fixture("H")
        var basket = PhotoBasket()
        basket.toggle(x)  // отмечено человеком, вне групп
        basket.apply([Self.group(.similar, [k, h], keep: k)], suggestFor: Self.all)
        #expect(basket.keys == [x, h])
        basket.toggle(h)
        basket.toggle(h)  // h — теперь отметка человека
        basket.apply([Self.group(.similar, [h, k], keep: h)], suggestFor: Self.all)
        #expect(basket.keys == [x, h, k])
        basket.apply([], suggestFor: Self.all)
        #expect(basket.keys == [x, h])
    }

    @Test func allMarkedDetection() {
        var basket = PhotoBasket()
        let g = Self.group(.duplicates, [Self.a, Self.b], keep: Self.a)
        basket.apply([g], suggestFor: Self.all)
        #expect(!basket.allMarked(g))
        basket.toggle(Self.a)
        #expect(basket.allMarked(g))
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
