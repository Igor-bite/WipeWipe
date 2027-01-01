import CoreGraphics
import Foundation
import ImageIO

/// Отпечаток изображения для поиска пересохранённых копий: пропорции, dHash, битмап 16×16 RGB и
/// гистограмма 4×4×4. Совпасть должно всё сразу.
public struct VisualSignature: Equatable, Sendable {
    public enum SignatureError: Error { case unreadable }

    /// Меняется вместе с алгоритмом: старые записи кэша тогда не используются.
    static let version = 1

    static let maxAspectDifference = 0.02
    static let maxHashDistance = 10
    static let maxBitmapDifference = 9.0
    static let minHistogramOverlap = 0.85

    private static let side = 64
    private static let bitmapSide = 16
    private static let bins = 4

    let aspect: Double
    let hash: UInt64
    let bitmap: [UInt8]
    /// Доли пикселей × 65535.
    let histogram: [UInt16]

    /// `aspect` — пропорции оригинала, если `image` — его уменьшенная копия.
    public init(image: CGImage, aspect: Double? = nil) {
        self.aspect = aspect ?? Double(image.width) / Double(max(1, image.height))
        hash = ImagePrimitives.dHash(image)
        let side = Self.side, bins = Self.bins, cells = Self.bitmapSide
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        var sums = [Int](repeating: 0, count: cells * cells * 3)
        var weights = [Double](repeating: 0, count: bins * bins * bins)
        let block = side / cells
        for y in 0..<side {
            for x in 0..<side {
                let p = (y * side + x) * 4
                let cell = ((y / block) * cells + x / block) * 3
                // Пиксель делится между соседними корзинами: сжатие не перебрасывает его целиком через границу.
                var low = (0, 0, 0), part = (0.0, 0.0, 0.0)
                for c in 0..<3 {
                    let v = pixels[p + c]
                    sums[cell + c] += Int(v)
                    let position = Double(v) / 255 * Double(bins - 1)
                    let l = min(Int(position), bins - 2)
                    switch c {
                    case 0: low.0 = l; part.0 = position - Double(l)
                    case 1: low.1 = l; part.1 = position - Double(l)
                    default: low.2 = l; part.2 = position - Double(l)
                    }
                }
                for corner in 0..<8 {
                    let r = corner & 1, g = (corner >> 1) & 1, b = corner >> 2
                    let w = (r == 1 ? part.0 : 1 - part.0) * (g == 1 ? part.1 : 1 - part.1)
                        * (b == 1 ? part.2 : 1 - part.2)
                    weights[((low.0 + r) * bins + low.1 + g) * bins + low.2 + b] += w
                }
            }
        }
        bitmap = sums.map { UInt8($0 / (block * block)) }
        histogram = weights.map { UInt16(($0 / Double(side * side) * 65_535).rounded()) }
    }

    /// Уменьшенное изображение файла (поворот EXIF учтён); файл читается, но не меняется.
    public static func make(fileAt url: URL) throws -> VisualSignature {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw SignatureError.unreadable }
        let aspect = aspect(of: source)
        func thumbnail(_ create: CFString) -> CGImage? {
            CGImageSourceCreateThumbnailAtIndex(source, 0, [
                create: true, kCGImageSourceThumbnailMaxPixelSize: 256, kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary)
        }
        // Встроенное превью быстрее, но бывает с чёрными полями: тогда пропорции не сойдутся.
        if let quick = thumbnail(kCGImageSourceCreateThumbnailFromImageIfAbsent), max(quick.width, quick.height) >= 128,
           aspect.map({ sameAspect($0, Double(quick.width) / Double(max(1, quick.height))) }) ?? true {
            return VisualSignature(image: quick, aspect: aspect)
        }
        guard let full = thumbnail(kCGImageSourceCreateThumbnailFromImageAlways) else { throw SignatureError.unreadable }
        return VisualSignature(image: full, aspect: aspect)
    }

    private static func aspect(of source: CGImageSource) -> Double? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0
        else { return nil }
        let orientation = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? h / w : w / h
    }

    private static func sameAspect(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= maxAspectDifference * max(a, b)
    }

    /// Чем меньше, тем ближе; nil — не похожи.
    func distance(to other: VisualSignature) -> Double? {
        guard (hash ^ other.hash).nonzeroBitCount <= Self.maxHashDistance, Self.sameAspect(aspect, other.aspect)
        else { return nil }
        var difference = 0
        for i in bitmap.indices { difference += abs(Int(bitmap[i]) - Int(other.bitmap[i])) }
        let mean = Double(difference) / Double(bitmap.count)
        guard mean <= Self.maxBitmapDifference else { return nil }
        var overlap = 0
        for i in histogram.indices { overlap += Int(min(histogram[i], other.histogram[i])) }
        return Double(overlap) / 65_535 >= Self.minHistogramOverlap ? mean : nil
    }

    public func looksLike(_ other: VisualSignature) -> Bool { distance(to: other) != nil }

    // MARK: Хранение

    private static let byteCount = 16 + bitmapSide * bitmapSide * 3 + bins * bins * bins * 2

    public var data: Data {
        var d = Data(capacity: Self.byteCount)
        withUnsafeBytes(of: aspect.bitPattern.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: hash.littleEndian) { d.append(contentsOf: $0) }
        d.append(contentsOf: bitmap)
        for v in histogram { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    public init?(data: Data) {
        guard data.count == Self.byteCount else { return nil }
        let b = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> UInt64 {
            (0..<count).reduce(0) { $0 | UInt64(b[at + $1]) << UInt64(8 * $1) }
        }
        aspect = Double(bitPattern: number(0, 8))
        hash = number(8, 8)
        let end = 16 + Self.bitmapSide * Self.bitmapSide * 3
        bitmap = Array(b[16..<end])
        histogram = stride(from: end, to: b.count, by: 2).map { UInt16(number($0, 2)) }
    }
}
