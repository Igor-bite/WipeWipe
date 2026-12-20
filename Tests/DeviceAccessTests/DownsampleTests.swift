import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DeviceAccess

struct DownsampleTests {
    private func png(width: Int, height: Int) throws -> URL {
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(ctx.makeImage())
        let url = FileManager.default.temporaryDirectory.appending(path: "WipeWipeTests-\(UUID().uuidString).png")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func downsamplesLongestSideOffMainActor() async throws {
        let url = try png(width: 1200, height: 600)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try await ImageCapturePhotoSource.downsample(url, maxPixel: 300, name: "x.png")
        #expect(max(image.width, image.height) == 300)
    }

    @Test func undecodableFileThrows() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "WipeWipeTests-\(UUID().uuidString).heic")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: (any Error).self) {
            _ = try await ImageCapturePhotoSource.downsample(url, maxPixel: 300, name: "bad.heic")
        }
    }
}
