import Foundation
import Synchronization
import Testing
@testable import WipeCore

/// iPhone (содержимое в памяти, счётчик чтений) против папки на диске.
private final class MatchEnv: Sendable {
    let root = tmpDir()
    private let log = Mutex<[String]>([])
    let phone: [PhotoKey: Data]
    let items: [PhotoItem]
    let readError: [String: DeviceError]
    var reads: Int { log.withLock { $0.count } }

    init(_ photos: [(PhotoItem, Data)], readError: [String: DeviceError] = [:]) {
        items = photos.map(\.0)
        phone = Dictionary(uniqueKeysWithValues: photos.map { ($0.0.key, $0.1) })
        self.readError = readError
    }

    func match(readLocal: @escaping @Sendable (URL, Range<Int64>) throws -> Data = FileSampling.read) async throws -> ExactMatches {
        let index = try DiskIndex.build(folders: [root], sizes: Set(items.map(\.key.size)), includeImages: false)
        return try await ExportMatcher(
            read: { [self] item, offset, length in
                log.withLock { $0.append(item.key.name) }
                if let e = readError[item.key.name] { throw e }
                return phone[item.key]!.subdata(in: Int(offset)..<Int(offset) + length)
            }, readLocal: readLocal
        ).match(items, index: index, folders: [root])
    }
}

private func bytes(_ n: Int, seed: UInt8) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31) &+ seed }) }
private func photo(_ name: String, _ data: Data) -> (PhotoItem, Data) {
    (.fixture(name: name, size: Int64(data.count)), data)
}

struct ExportMatcherTests {
    private let big = bytes(400_000, seed: 1)

    @Test func noFileOfThatSizeMeansNewWithoutReading() async throws {
        let p = photo("IMG_1.HEIC", big)
        let env = MatchEnv([p])
        writeFile(env.root, "IMG_1.HEIC", bytes(10, seed: 1))  // то же имя, другой размер
        let r = try await env.match()
        #expect(r.byKey.isEmpty && r.unverified == 0)
        #expect(env.reads == 0)
    }

    @Test func sameNameAndSizeMatchesWithoutReading() async throws {
        let p = photo("IMG_Й.HEIC", big)
        let env = MatchEnv([p])
        writeFile(env.root, "x/img_й.heic".decomposedStringWithCanonicalMapping, big)
        #expect(try await env.match().byKey[p.0.key] != nil)
        #expect(env.reads == 0)
    }

    @Test func renamedFileMatchesByThreeSamples() async throws {
        let p = photo("IMG_1.HEIC", big)
        let env = MatchEnv([p])
        writeFile(env.root, "A1B2.heic", big)
        #expect(try await env.match().byKey[p.0.key] != nil)
        #expect(env.reads == 3)
    }

    @Test(arguments: [0, 200_000, 399_999]) func changedSampleIsNotAMatch(at: Int) async throws {
        var other = big
        other[at] ^= 0xFF
        let env = MatchEnv([photo("IMG_1.HEIC", big)])
        writeFile(env.root, "other.heic", other)
        #expect(try await env.match().byKey.isEmpty)
        if at == 0 { #expect(env.reads == 1) }  // выход на первом несовпадении
    }

    @Test func picksTheRightOneAmongSameSizeFiles() async throws {
        let p = photo("IMG_1.HEIC", big)
        let env = MatchEnv([p])
        writeFile(env.root, "a.heic", bytes(400_000, seed: 9))
        writeFile(env.root, "b.heic", big)
        #expect(try await env.match().byKey[p.0.key]?.lastPathComponent == "b.heic")
        #expect(env.reads == 3)  // кусок с iPhone читается один раз на всех кандидатов
    }

    @Test func phoneReadErrorMeansUnverifiedAndNew() async throws {
        let a = photo("A.HEIC", big), b = photo("B.HEIC", bytes(400_001, seed: 2))
        let env = MatchEnv([a, b], readError: ["A.HEIC": .service("сбой")])
        writeFile(env.root, "1.heic", a.1)
        writeFile(env.root, "2.heic", b.1)
        let r = try await env.match()
        #expect(Set(r.byKey.keys) == [b.0.key])
        #expect(r.unverified == 1)
    }

    @Test func unreadableLocalFileIsSkipped() async throws {
        let env = MatchEnv([photo("A.HEIC", big)])
        writeFile(env.root, "1.heic", big)
        struct Broken: Error {}
        let r = try await env.match(readLocal: { _, _ in throw Broken() })
        #expect(r.byKey.isEmpty && r.unverified == 1)
    }

    @Test func disconnectStopsTheComparison() async throws {
        let env = MatchEnv([photo("A.HEIC", big)], readError: ["A.HEIC": .disconnected])
        writeFile(env.root, "1.heic", big)
        await #expect(throws: DeviceError.disconnected) { try await env.match() }
    }

    @Test func ejectedDiskStopsTheComparison() async throws {
        let env = MatchEnv([photo("A.HEIC", big)])
        writeFile(env.root, "1.heic", big)
        let root = env.root
        await #expect(throws: CompareError.folderUnavailable(root)) {
            try await env.match(readLocal: { url, range in
                try FileManager.default.removeItem(at: root)
                return try FileSampling.read(url, range)
            })
        }
    }

    // MARK: Статусы

    private let disk = URL(filePath: "/disk/a"), look = URL(filePath: "/disk/b")

    @Test func livePhotoStatusTable() {
        let still = PhotoItem.fixture(name: "L.HEIC", group: "L", kind: .livePhoto)
        let video = PhotoItem.fixture(name: "L.MOV", uti: "com.apple.quicktime-movie", group: "L", kind: .livePhoto)
        let units = photoUnits([still, video])
        func status(_ exact: [PhotoItem], visual: Bool) -> ExportStatus? {
            exportStatuses(
                units: units, exact: Dictionary(uniqueKeysWithValues: exact.map { ($0.key, disk) }),
                visual: visual ? [still.key: look] : [:])[still.key]
        }
        #expect(status([still, video], visual: false) == .onDisk(disk))
        #expect(status([still], visual: false) == .new)
        #expect(status([video], visual: false) == .new)
        #expect(status([video], visual: true) == .looksLike(look))
        #expect(status([], visual: true) == .new)
        #expect(status([], visual: false) == .new)
        #expect(visualCandidates(units: units, exact: [:]).isEmpty)
        #expect(visualCandidates(units: units, exact: [video.key: disk]).map(\.key) == [still.key])
        #expect(visualCandidates(units: units, exact: [still.key: disk]).isEmpty)
    }

    @Test func everyMemberGetsTheUnitStatus() {
        let a = PhotoItem.fixture(name: "L.HEIC", group: "L")
        let b = PhotoItem.fixture(name: "L.MOV", uti: "com.apple.quicktime-movie", group: "L")
        let s = exportStatuses(units: photoUnits([a, b]), exact: [a.key: disk], visual: [:])
        #expect(s == [a.key: .new, b.key: .new])
    }
}
