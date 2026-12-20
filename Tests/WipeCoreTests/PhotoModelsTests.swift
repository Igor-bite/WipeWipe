import Foundation
import Testing
import WipeCore

@Test func expandGroupsIncludesPairs() {
    let heic = PhotoItem.fixture(name: "IMG_1.HEIC", group: "G1")
    let mov  = PhotoItem.fixture(name: "IMG_1.MOV",  group: "G1")
    let solo = PhotoItem.fixture(name: "IMG_2.HEIC", group: nil)
    let r = expandGroups([heic], in: [heic, mov, solo])
    #expect(Set(r.map(\.key.name)) == ["IMG_1.HEIC", "IMG_1.MOV"])
    #expect(expandGroups([solo], in: [heic, mov, solo]).count == 1)
}

@Test func expandGroupsHasNoDuplicatesWhenWholeGroupSelected() {
    let heic = PhotoItem.fixture(name: "IMG_1.HEIC", group: "G1")
    let mov  = PhotoItem.fixture(name: "IMG_1.MOV",  group: "G1")
    let other = PhotoItem.fixture(name: "IMG_3.HEIC", group: "G2")
    let r = expandGroups([mov, heic], in: [heic, mov, other])
    #expect(r.map(\.key.name) == ["IMG_1.HEIC", "IMG_1.MOV"])
}

@Test func expandGroupsKeepsSelectedMissingFromCatalog() {
    let gone = PhotoItem.fixture(name: "IMG_9.HEIC", group: "G9")
    #expect(expandGroups([gone], in: []).map(\.key.name) == ["IMG_9.HEIC"])
}

@Test func photoKeyDescriptionIsStable() {
    let k = PhotoKey(name: "IMG_1.HEIC", size: 10, created: Date(timeIntervalSince1970: 100))
    #expect(k.description == "IMG_1.HEIC|10|100")
}

@Test func photoKeyTruncatesToWholeSecondsSoEqualityMatchesDescription() throws {
    let a = PhotoKey(name: "IMG_1.HEIC", size: 10, created: Date(timeIntervalSince1970: 100.7))
    let b = PhotoKey(name: "IMG_1.HEIC", size: 10, created: Date(timeIntervalSince1970: 100.2))
    #expect(a == b)
    #expect(a.description == "IMG_1.HEIC|10|100")
    let decoded = try JSONDecoder().decode(PhotoKey.self, from: JSONEncoder().encode(a))
    #expect(decoded == a)
}

@Test func photoItemIdIsKey() {
    let item = PhotoItem.fixture(name: "IMG_5.PNG", size: 7)
    #expect(item.id == item.key)
}
