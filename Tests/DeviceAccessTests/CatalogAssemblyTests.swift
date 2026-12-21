import Foundation
import Testing
import WipeCore
@testable import DeviceAccess

private func input(
    _ name: String, size: Int64 = 10, uti: String = "public.heic", group: String? = nil,
    sidecars: [CatalogInput<String>] = []
) -> CatalogInput<String> {
    CatalogInput(
        file: name, key: PhotoKey(name: name, size: size, created: Date(timeIntervalSince1970: 100)),
        uti: uti, groupUUID: group, sidecars: sidecars)
}

private let mov = "com.apple.quicktime-movie"
private let aae = "com.apple.photos.aae.not-registered"

private func summary(_ parts: [CatalogPart<String>]) -> [String] {
    parts.map { "\($0.file)|\($0.groupID ?? "-")|\($0.kind.rawValue)|\($0.attachments.joined(separator: ","))" }
}

@Test func livePhotoWithGroupUUIDStaysTogether() {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", group: "G1"),
        input("IMG_1.MOV", uti: mov, group: "G1"),
    ])
    #expect(summary(parts) == ["IMG_1.HEIC|G1|livePhoto|", "IMG_1.MOV|G1|livePhoto|"])
}

// Ревью, Important 1: MOV есть в mediaFiles и одновременно в sidecarFiles HEIC, groupUUID нет.
@Test func listedMediaSidecarWithoutGroupUUIDSharesSyntheticGroup() {
    let movInput = input("IMG_1.MOV", uti: mov)
    let parts = assembleCatalog([
        input("IMG_1.HEIC", sidecars: [movInput]),
        movInput,
        input("IMG_2.HEIC"),
    ])
    let g = "sidecar:IMG_1.HEIC|10|100"
    #expect(summary(parts) == [
        "IMG_1.HEIC|\(g)|livePhoto|", "IMG_1.MOV|\(g)|livePhoto|", "IMG_2.HEIC|-|photo|",
    ])
}

@Test func unlistedMediaSidecarBecomesItemRightAfterPrimary() {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", sidecars: [input("IMG_1.MOV", uti: mov)]),
        input("IMG_2.HEIC"),
    ])
    let g = "sidecar:IMG_1.HEIC|10|100"
    #expect(summary(parts) == [
        "IMG_1.HEIC|\(g)|livePhoto|", "IMG_1.MOV|\(g)|livePhoto|", "IMG_2.HEIC|-|photo|",
    ])
}

@Test func sidecarGroupUUIDIsReusedWhenPrimaryHasNone() {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", sidecars: [input("IMG_1.MOV", uti: mov, group: "G7")]),
        input("IMG_1.MOV", uti: mov, group: "G7"),
    ])
    #expect(summary(parts) == ["IMG_1.HEIC|G7|livePhoto|", "IMG_1.MOV|G7|livePhoto|"])
}

@Test func nonMediaSidecarsAreAttachmentsNotItems() {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", sidecars: [input("IMG_1.AAE", uti: aae), input("IMG_1.XMP", uti: "public.xml")])
    ])
    #expect(summary(parts) == ["IMG_1.HEIC|-|photo|IMG_1.AAE,IMG_1.XMP"])
}

@Test func duplicateKeysKeepFirst() {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", group: "G1"),
        input("IMG_1.HEIC", group: "G2"),
        input("IMG_3.MOV", uti: mov),
    ])
    #expect(summary(parts) == ["IMG_1.HEIC|G1|photo|", "IMG_3.MOV|-|video|"])
}

// Ревью, Important 2: delete расширяет выбор до всей группы текущего каталога.
@Test func targetsExpandToWholeGroup() throws {
    let heic = PhotoItem(
        key: PhotoKey(name: "IMG_1.HEIC", size: 1, created: Date(timeIntervalSince1970: 0)), dcimPath: nil,
        uti: "public.heic", pixelWidth: 1, pixelHeight: 1, durationSeconds: nil, groupID: "G1", kind: .livePhoto)
    let pair = PhotoItem(
        key: PhotoKey(name: "IMG_1.MOV", size: 2, created: Date(timeIntervalSince1970: 0)), dcimPath: nil,
        uti: mov, pixelWidth: 1, pixelHeight: 1, durationSeconds: 1, groupID: "G1", kind: .livePhoto)
    let solo = PhotoItem(
        key: PhotoKey(name: "IMG_2.HEIC", size: 3, created: Date(timeIntervalSince1970: 0)), dcimPath: nil,
        uti: "public.heic", pixelWidth: 1, pixelHeight: 1, durationSeconds: nil, groupID: nil, kind: .photo)
    let catalog = [heic, pair, solo]
    #expect(try expandTargets([heic], catalog: catalog).map(\.key.name) == ["IMG_1.HEIC", "IMG_1.MOV"])
    #expect(try expandTargets([pair], catalog: catalog).map(\.key.name) == ["IMG_1.HEIC", "IMG_1.MOV"])
    #expect(try expandTargets([solo], catalog: catalog).map(\.key.name) == ["IMG_2.HEIC"])
    let stranger = PhotoItem(
        key: PhotoKey(name: "IMG_9.HEIC", size: 9, created: Date(timeIntervalSince1970: 0)), dcimPath: nil,
        uti: "public.heic", pixelWidth: 1, pixelHeight: 1, durationSeconds: nil, groupID: "G1", kind: .photo)
    #expect(throws: DeviceError.service("фото не из текущего каталога: IMG_9.HEIC")) {
        try expandTargets([heic, stranger], catalog: catalog)
    }
}

// Ревью r2 (R12): удаление расширяет группу и идемпотентно в пределах сессии.
private func photo(_ name: String, group: String? = nil) -> PhotoItem {
    PhotoItem(
        key: PhotoKey(name: name, size: 1, created: Date(timeIntervalSince1970: 0)), dcimPath: nil,
        uti: name.hasSuffix(".MOV") ? mov : "public.heic", pixelWidth: 1, pixelHeight: 1, durationSeconds: nil,
        groupID: group, kind: group == nil ? .photo : .livePhoto)
}

// Финальное ревью (I1): источник удаляет ровно переданное — группы собирает вызывающий (единица конвейера).
@Test func deletionPlanDeletesOnlyGivenItemsWithoutRegrouping() throws {
    let heic = photo("IMG_1.HEIC", group: "G1"), pair = photo("IMG_1.MOV", group: "G1")
    let plan = try planDeletion([heic], catalog: [heic, pair], deletedKeys: [])
    #expect(plan.toDelete.map(\.key.name) == ["IMG_1.HEIC"])
    #expect(plan.alreadyDeleted.isEmpty)
    // Каталог источника перестроился и группа изменилась — всё равно только переданное.
    let solo = photo("IMG_1.HEIC")
    let regrouped = try planDeletion([solo], catalog: [heic, pair], deletedKeys: [])
    #expect(regrouped.toDelete.map(\.key.name) == ["IMG_1.HEIC"])
}

@Test func deletionPlanReturnsAlreadyDeletedWithoutDeviceCall() throws {
    // После delete([heic]) MOV удалён вместе с ним и убран из каталога; delete([mov]) не должен падать.
    let heic = photo("IMG_1.HEIC", group: "G1"), pair = photo("IMG_1.MOV", group: "G1"), solo = photo("IMG_2.HEIC")
    let deleted: Set<PhotoKey> = [heic.key, pair.key]
    let plan = try planDeletion([pair], catalog: [solo], deletedKeys: deleted)
    #expect(plan.toDelete.isEmpty)
    #expect(plan.alreadyDeleted == [pair.key])
    let mixed = try planDeletion([pair, solo], catalog: [solo], deletedKeys: deleted)
    #expect(mixed.toDelete.map(\.key.name) == ["IMG_2.HEIC"])
    #expect(mixed.alreadyDeleted == [pair.key])
}

@Test func deletionPlanSkipsKeysNotInCatalogButFailsWhenNothingKnown() throws {
    let solo = photo("IMG_2.HEIC"), stranger = photo("IMG_9.HEIC")
    let plan = try planDeletion([solo, stranger], catalog: [solo], deletedKeys: [])
    #expect(plan.toDelete.map(\.key.name) == ["IMG_2.HEIC"])
    #expect(plan.alreadyDeleted.isEmpty)
    #expect(throws: DeviceError.service("фото не из текущего каталога: IMG_9.HEIC")) {
        try planDeletion([stranger], catalog: [solo], deletedKeys: [])
    }
}

// Ревью r2 (R13): выгрузка — только сам файл и его AAE/XMP, без пары.
@Test func downloadTargetsAreItemAndAttachmentsOnly() throws {
    let parts = assembleCatalog([
        input("IMG_1.HEIC", group: "G1", sidecars: [input("IMG_1.AAE", uti: aae)]),
        input("IMG_1.MOV", uti: mov, group: "G1"),
    ])
    let byKey = Dictionary(uniqueKeysWithValues: parts.map { ($0.key, $0) })
    let heicKey = PhotoKey(name: "IMG_1.HEIC", size: 10, created: Date(timeIntervalSince1970: 100))
    let movKey = PhotoKey(name: "IMG_1.MOV", size: 10, created: Date(timeIntervalSince1970: 100))
    #expect(try downloadTargets(for: heicKey, lookup: { byKey[$0] }) == ["IMG_1.HEIC", "IMG_1.AAE"])
    #expect(try downloadTargets(for: movKey, lookup: { byKey[$0] }) == ["IMG_1.MOV"])
    let missing = PhotoKey(name: "IMG_9.HEIC", size: 1, created: Date(timeIntervalSince1970: 0))
    #expect(throws: DeviceError.service("фото не из текущего каталога: IMG_9.HEIC")) {
        try downloadTargets(for: missing) { byKey[$0] }
    }
}

@Test func uniqueFilenameNeverReusesExisting() {
    #expect(uniqueFilename("IMG_1.HEIC", existing: []) == "IMG_1.HEIC")
    #expect(uniqueFilename("IMG_1.HEIC", existing: ["IMG_1.HEIC"]) == "IMG_1-1.HEIC")
    #expect(uniqueFilename("IMG_1.HEIC", existing: ["IMG_1.HEIC", "IMG_1-1.HEIC"]) == "IMG_1-2.HEIC")
    #expect(uniqueFilename("README", existing: ["README"]) == "README-1")
}
