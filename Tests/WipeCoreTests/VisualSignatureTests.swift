import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import WipeCore

private func jpeg(_ image: CGImage, quality: Double = 0.9, maxPixel: Int? = nil) -> Data {
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
    if let maxPixel { options[kCGImageDestinationImageMaxPixelSize] = maxPixel }
    CGImageDestinationAddImage(dest, image, options as CFDictionary)
    CGImageDestinationFinalize(dest)
    return data as Data
}

private func cropped(_ image: CGImage, _ rect: CGRect) -> CGImage { image.cropping(to: rect)! }

struct VisualSignatureTests {
    private let root = tmpDir()

    private func file(_ name: String, _ data: Data) -> DiskFile {
        let url = writeFile(root, name, data)
        return DiskFile(url: url, size: Int64(data.count), modified: Date(timeIntervalSince1970: 1_000))
    }

    @Test(arguments: 1...12) func recompressedAndShrunkCopyLooksTheSame(seed: Int) throws {
        let image = TestImages.scene(seed: UInt64(seed))
        let original = VisualSignature(image: image)
        let squeezed = try VisualSignature.make(fileAt: file("a\(seed).jpg", jpeg(image, quality: 0.3)).url)
        let small = try VisualSignature.make(fileAt: file("b\(seed).jpg", jpeg(image, maxPixel: 128)).url)
        #expect(original.looksLike(squeezed))
        #expect(original.looksLike(small))
    }

    @Test func differentScenesDoNotMatch() {
        let all = (1...20).map { VisualSignature(image: TestImages.scene(seed: UInt64($0))) }
        for i in all.indices { for j in all.indices where j > i { #expect(!all[i].looksLike(all[j])) } }
    }

    @Test(arguments: 1...12) func shiftedFrameDoesNotMatch(seed: Int) {
        let a = VisualSignature(image: TestImages.scene(seed: UInt64(seed)))
        let b = VisualSignature(image: TestImages.scene(seed: UInt64(seed), jitter: 50))
        #expect(!a.looksLike(b))
    }

    @Test func differentProportionsDoNotMatch() {
        let image = TestImages.gradient(size: 400)
        let a = VisualSignature(image: image)
        let b = VisualSignature(image: cropped(image, CGRect(x: 0, y: 0, width: 400, height: 300)))
        #expect(!a.looksLike(b))
    }

    @Test func survivesStorage() throws {
        let a = VisualSignature(image: TestImages.scene(seed: 3))
        #expect(VisualSignature(data: a.data) == a)
        #expect(VisualSignature(data: Data([1, 2, 3])) == nil)
    }

    // MARK: Поиск

    private func matcher(_ store: IndexStore?, _ images: [String: CGImage]) -> VisualMatcher {
        VisualMatcher(store: store) { item in
            guard let image = images[item.key.name] else { throw DeviceError.service("нет превью") }
            return image
        }
    }

    @Test func findsCopyAndSkipsBrokenFiles() async throws {
        let scene = TestImages.scene(seed: 5)
        let disk = [
            file("broken.jpg", Data("не картинка".utf8)), file("other.jpg", jpeg(TestImages.scene(seed: 6))),
            file("copy.jpg", jpeg(scene, quality: 0.4)),
        ]
        let a = PhotoItem.fixture(name: "A.HEIC"), b = PhotoItem.fixture(name: "B.HEIC"), c = PhotoItem.fixture(name: "C.HEIC")
        let found = try await matcher(nil, ["A.HEIC": scene, "B.HEIC": TestImages.scene(seed: 7)])
            .match([a, b, c], images: disk, folders: [root])
        #expect(found == [a.key: disk[2].url])
    }

    @Test func diskSignatureCacheDependsOnSizeAndDate() throws {
        let store = try IndexStore.inMemory()
        let f = file("a.jpg", jpeg(TestImages.scene(seed: 1)))
        let s = VisualSignature(image: TestImages.scene(seed: 1))
        try store.putDiskSignatures([(f, s)])
        #expect(try store.diskSignatures(for: [f]) == [f: s])
        #expect(try store.diskSignatures(for: [DiskFile(url: f.url, size: f.size + 1, modified: f.modified)]).isEmpty)
        #expect(try store.diskSignatures(for: [DiskFile(url: f.url, size: f.size, modified: f.modified + 10)]).isEmpty)
    }

    @Test func secondRunUsesTheCache() async throws {
        let store = try IndexStore.inMemory()
        let scene = TestImages.scene(seed: 5)
        let f = file("copy.jpg", jpeg(scene))
        let a = PhotoItem.fixture(name: "A.HEIC")
        _ = try await matcher(store, ["A.HEIC": scene]).match([a], images: [f], folders: [root])
        try FileManager.default.removeItem(at: f.url)
        // Ни превью, ни файла на диске больше не нужно.
        #expect(try await matcher(store, [:]).match([a], images: [f], folders: [root]) == [a.key: f.url])
    }

    @Test func missingFolderStops() async throws {
        let gone = root.appending(path: "нет")
        let f = DiskFile(url: gone.appending(path: "a.jpg"), size: 1, modified: .distantPast)
        let m = matcher(nil, ["IMG_0001.HEIC": TestImages.scene(seed: 1)])
        await #expect(throws: CompareError.folderUnavailable(gone)) {
            try await m.match([.fixture()], images: [f], folders: [gone])
        }
    }
}
