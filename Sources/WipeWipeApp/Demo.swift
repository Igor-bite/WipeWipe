#if DEBUG
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WipeCore

/// Придуманный iPhone для проверки экранов без устройства. Ничего реального не трогает: журнал и индекс — во
/// временной папке, настройки — в отдельном наборе. `WIPEWIPE_DEMO_DEST` — сразу выбрать папку назначения.
enum Demo {
    private static let udid = "DEMO"

    @MainActor static func makeModel() -> AppModel {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let base = fm.temporaryDirectory.appending(path: "WipeWipeDemo-\(ProcessInfo.processInfo.processIdentifier)")
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        let suite = "wipewipe.demo"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let phone = DemoPhone(files: Self.files())
        if let path = env["WIPEWIPE_DEMO_DEST"] {
            let destination = URL(filePath: path)
            AppSettings(archiveRoot: destination).save(to: defaults)
            if (try? fm.contentsOfDirectory(atPath: path))?.isEmpty == true { fill(destination, from: phone) }
        }
        return AppModel(
            bridge: DemoBridge(udid: udid, phone: phone), defaults: defaults, supportBase: base,
            backends: [udid: AppModel.PhotoBackend(source: phone, media: phone, camera: nil)], updatesItself: false)
    }

    /// 260 фото: обычные, Live Photo с видео, видео; часть — без пути в DCIM, как на настоящем iPhone.
    private static func files() -> [(PhotoItem, Data)] {
        var result: [(PhotoItem, Data)] = []
        let now = Date()
        for i in 0..<260 {
            let created = now.addingTimeInterval(-Double(i) * 3600 * 9)
            let name = String(format: "IMG_%04d", 2000 - i)
            func add(_ ext: String, _ uti: String, _ data: Data, _ kind: PhotoKind, seconds: Double? = nil, group: String? = nil) {
                let file = "\(name).\(ext)"
                result.append((PhotoItem(
                    key: PhotoKey(name: file, size: Int64(data.count), created: created),
                    dcimPath: i % 6 == 5 ? nil : "/DCIM/100APPLE/\(file)", uti: uti, pixelWidth: 640, pixelHeight: 480,
                    durationSeconds: seconds, groupID: group, kind: kind), data))
            }
            if i % 11 == 3 {
                add("MOV", "com.apple.quicktime-movie", noise(300_000 + i * 1000, seed: i), .video, seconds: Double(5 + i))
            } else if i % 4 == 0 {
                add("JPG", "public.jpeg", jpeg(seed: i, width: 640), .livePhoto, group: "G\(i)")
                add("MOV", "com.apple.quicktime-movie", noise(90_000 + i * 1000, seed: i), .livePhoto, group: "G\(i)")
            } else {
                add("JPG", "public.jpeg", jpeg(seed: i, width: 640), .photo)
            }
        }
        return result
    }

    /// Папка, в которую «уже скачивали»: старые фото — как есть, часть — под чужими именами, часть — пережатая.
    private static func fill(_ root: URL, from phone: DemoPhone) {
        let dir = root.appending(path: "Старый архив")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, (item, data)) in phone.files.enumerated() where n > 60 {
            let name = item.key.name
            switch n % 10 {
            case 0: try? data.write(to: dir.appending(path: "Отпуск \(n).\(name.suffix(3).lowercased())"))
            case 1 where item.kind == .photo:
                let seed = 2000 - (Int(name.dropFirst(4).prefix(4)) ?? 0)
                try? jpeg(seed: seed, width: 320).write(to: dir.appending(path: "\(name.prefix(8)) (пережато).jpg"))
            case 2: break
            default: try? data.write(to: dir.appending(path: name))
            }
        }
    }

    private static func noise(_ count: Int, seed: Int) -> Data {
        var x = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        return Data((0..<count).map { _ in x ^= x << 13; x ^= x >> 7; x ^= x << 17; return UInt8(truncatingIfNeeded: x) })
    }

    fileprivate static func image(seed: Int, width: Int) -> CGImage {
        let height = width * 3 / 4
        let c = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        var g = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat { g ^= g << 13; g ^= g >> 7; g ^= g << 17; return CGFloat(g % 1000) / 1000 }
        func color() -> CGColor { CGColor(srgbRed: random(), green: random(), blue: random(), alpha: 1) }
        let w = CGFloat(width), h = CGFloat(height)
        c.setFillColor(color())
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for _ in 0..<7 {
            c.setFillColor(color())
            let r = CGRect(x: random() * w * 0.8, y: random() * h * 0.8, width: w * (0.1 + random() * 0.4), height: h * (0.1 + random() * 0.4))
            if random() > 0.5 { c.fillEllipse(in: r) } else { c.fill(r) }
        }
        return c.makeImage()!
    }

    private static func jpeg(seed: Int, width: Int) -> Data {
        let data = NSMutableData()
        let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image(seed: seed, width: width), [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(d)
        return data as Data
    }
}

/// Память придуманного iPhone: фото и DCIM.
private final class DemoPhone: PhotoSource, ReadOnlyRemoteFileSystem, @unchecked Sendable {
    let deletionMode: DeletionMode = .recentlyDeleted
    private let lock = NSLock()
    private var stored: [(PhotoItem, Data)]

    init(files: [(PhotoItem, Data)]) { stored = files }

    var files: [(PhotoItem, Data)] { lock.withLock { stored } }

    private func data(_ item: PhotoItem) throws -> Data {
        guard let hit = files.first(where: { $0.0.key == item.key }) else { throw DeviceError.service("нет файла") }
        return hit.1
    }

    func catalog() async throws -> [PhotoItem] { files.map(\.0) }

    func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        guard !item.isVideoFile else { return Demo.image(seed: Int(item.key.size % 9973), width: min(maxPixel, 640)) }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let s = CGImageSourceCreateWithData(try data(item) as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(s, 0, options) else { throw DeviceError.service("нет превью") }
        return image
    }

    func thumbnail(for item: PhotoItem, maxPixel: Int) async throws -> CGImage {
        try await analysisImage(for: item, maxPixel: maxPixel)
    }

    func read(_ item: PhotoItem, offset: Int64, length: Int) async throws -> Data {
        try await Task.sleep(for: .milliseconds(15))
        return try data(item).subdata(in: Int(offset)..<Int(offset) + length)
    }

    func download(_ item: PhotoItem, to directory: URL) async throws -> URL {
        try await Task.sleep(for: .milliseconds(120))
        let url = directory.appending(path: item.key.name)
        try data(item).write(to: url)
        return url
    }

    func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey> {
        let keys = Set(items.map(\.key))
        lock.withLock { stored.removeAll { keys.contains($0.0.key) } }
        return keys
    }

    func list(_ path: String) async throws -> [RemoteEntry] { [] }

    func info(_ path: String) async throws -> RemoteEntry {
        RemoteEntry(path: path, isDirectory: false, size: Int64(try data(at: path).count))
    }

    func download(_ path: String, to local: URL) async throws { try data(at: path).write(to: local) }

    func sha256(_ path: String) async throws -> String {
        SHA256.hash(data: try data(at: path)).map { String(format: "%02x", $0) }.joined()
    }

    private func data(at path: String) throws -> Data {
        guard let hit = files.first(where: { $0.0.dcimPath == path }) else { throw DeviceError.service("нет файла") }
        return hit.1
    }
}

private struct DemoBridge: DeviceBridging {
    let udid: String
    let phone: DemoPhone

    func listUDIDs() async throws -> [String] { [udid] }
    func info(udid: String) async throws -> DeviceInfo {
        DeviceInfo(udid: udid, name: "Демо iPhone", productType: "iPhone17,1", iosVersion: "26.0")
    }
    func requestPairing(udid: String) async throws {}
    func storage(udid: String) async throws -> StorageInfo {
        StorageInfo(totalBytes: 256_000_000_000, availableBytes: 9_400_000_000)
    }
    func mediaReadOnly(udid: String) async throws -> any ReadOnlyRemoteFileSystem { phone }
    func appDocuments(udid: String, bundleID: String) async throws -> any RemoteFileSystem {
        throw DeviceError.service("в демо нет файлов приложений")
    }
    func listApps(udid: String) async throws -> [AppInfo] {
        (1...14).map {
            AppInfo(bundleID: "demo.app\($0)", name: "Приложение \($0)", version: "1.\($0)", staticBytes: Int64($0) * 120_000_000,
                    dynamicBytes: Int64($0) * 300_000_000, fileSharingEnabled: false)
        }
    }
    func uninstallApp(udid: String, bundleID: String) async throws { throw DeviceError.service("демо") }
    func appIcon(udid: String, bundleID: String) async throws -> Data? { nil }
}
#endif
