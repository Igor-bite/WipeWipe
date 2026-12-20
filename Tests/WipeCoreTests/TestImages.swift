import CoreGraphics
import CoreImage
import Foundation

/// Синтетические изображения для тестов анализа (без бинарных фикстур).
enum TestImages {
    private static func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func solid(width: Int, height: Int, gray: CGFloat = 0.5) -> CGImage {
        let ctx = context(width, height)
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    /// Grayscale-изображение из байтов (первая строка — верх).
    static func gray(width: Int, height: Int, _ bytes: [UInt8]) -> CGImage {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// Левые `transparentColumns` колонок прозрачны, остальные — непрозрачный чёрный.
    static func halfTransparent(width: Int, height: Int, transparentColumns: Int) -> CGImage {
        let ctx = context(width, height)
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: transparentColumns, y: 0, width: width - transparentColumns, height: height))
        return ctx.makeImage()!
    }

    /// Вертикальные полосы шириной 1 пиксель.
    static func stripes(width: Int, height: Int) -> CGImage {
        let ctx = context(width, height)
        for x in 0..<width {
            ctx.setFillColor(CGColor(gray: x % 2 == 0 ? 0 : 1, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return ctx.makeImage()!
    }

    /// Горизонтальный градиент чёрный → белый.
    static func gradient(size: Int = 256, reversed: Bool = false) -> CGImage {
        let ctx = context(size, size)
        let colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1)]
        let g = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceGray(),
            colors: (reversed ? colors.reversed() : colors) as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(
            g, start: .zero, end: CGPoint(x: size, y: 0), options: [])
        return ctx.makeImage()!
    }

    /// Шахматная доска 8×8 клеток — резкая, высокочастотная.
    static func checkerboard(size: Int = 256, cells: Int = 16) -> CGImage {
        let ctx = context(size, size)
        let cell = CGFloat(size) / CGFloat(cells)
        for r in 0..<cells {
            for c in 0..<cells {
                ctx.setFillColor(CGColor(gray: (r + c) % 2 == 0 ? 0 : 1, alpha: 1))
                ctx.fill(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
            }
        }
        return ctx.makeImage()!
    }

    static func blurred(_ image: CGImage, radius: Double) -> CGImage {
        let ci = CIImage(cgImage: image).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return CIContext(options: [.useSoftwareRenderer: true])
            .createCGImage(ci, from: ci.extent)!
    }

    private struct SeededRNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Структурированная сцена: градиент фона + крупные фигуры; `seed` определяет раскладку,
    /// `jitter` сдвигает все фигуры на столько пикселей.
    static func scene(seed: UInt64, jitter: Int = 0, size: Int = 512) -> CGImage {
        var rng = SeededRNG(state: seed)
        let ctx = context(size, size)
        let bg0 = CGColor(
            red: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
            blue: .random(in: 0...1, using: &rng), alpha: 1)
        let bg1 = CGColor(
            red: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
            blue: .random(in: 0...1, using: &rng), alpha: 1)
        let g = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [bg0, bg1] as CFArray,
            locations: [0, 1])!
        let vertical = Bool.random(using: &rng)
        ctx.drawLinearGradient(
            g, start: .zero, end: vertical ? CGPoint(x: 0, y: size) : CGPoint(x: size, y: 0), options: [])
        let s = CGFloat(size)
        for i in 0..<6 {
            let w = CGFloat.random(in: s * 0.15...s * 0.4, using: &rng)
            let h = CGFloat.random(in: s * 0.15...s * 0.4, using: &rng)
            let x = CGFloat.random(in: 0...(s - w), using: &rng) + CGFloat(jitter)
            let y = CGFloat.random(in: 0...(s - h), using: &rng) + CGFloat(jitter)
            ctx.setFillColor(
                CGColor(
                    red: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
                    blue: .random(in: 0...1, using: &rng), alpha: 1))
            let rect = CGRect(x: x, y: y, width: w, height: h)
            if i % 2 == 0 { ctx.fill(rect) } else { ctx.fillEllipse(in: rect) }
        }
        return ctx.makeImage()!
    }
}
