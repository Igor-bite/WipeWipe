import Accelerate
import CoreGraphics
import Foundation
import Vision

public enum ImagePrimitives {
    public enum AnalysisError: Error { case badFeaturePrint, noResult, renderFailed }

    /// Рисует изображение в 8-битный grayscale буфер `width×height` (интерполяция .high).
    private static func grayPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard
                let ctx = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buffer : nil
    }

    /// 9×8 grayscale; бит `row*8+col` выставлен, когда левый пиксель ярче правого.
    public static func dHash(_ image: CGImage) -> UInt64 {
        guard let px = grayPixels(image, width: 9, height: 8) else { return 0 }
        var hash: UInt64 = 0
        for row in 0..<8 {
            for col in 0..<8 where px[row * 9 + col] > px[row * 9 + col + 1] {
                hash |= 1 << UInt64(row * 8 + col)
            }
        }
        return hash
    }

    /// Дисперсия Лапласиана 3×3 на grayscale (размер ограничен `maxPixel` по большей стороне, без апскейла).
    public static func blurVariance(
        _ image: CGImage, maxPixel: Int = AnalysisConfig.default.analysisMaxPixel
    ) -> Double {
        let longest = max(image.width, image.height)
        let scale = longest > maxPixel ? Double(maxPixel) / Double(longest) : 1
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard w >= 3, h >= 3, let gray = grayPixels(image, width: w, height: h) else { return 0 }

        let count = w * h
        var floats = [Float](repeating: 0, count: count)
        var out = [Float](repeating: 0, count: count)
        let kernel: [Float] = [0, 1, 0, 1, -4, 1, 0, 1, 0]

        let status: vImage_Error = gray.withUnsafeBytes { srcRaw in
            floats.withUnsafeMutableBytes { fRaw in
                out.withUnsafeMutableBytes { oRaw in
                    var src8 = vImage_Buffer(
                        data: UnsafeMutableRawPointer(mutating: srcRaw.baseAddress), height: vImagePixelCount(h),
                        width: vImagePixelCount(w), rowBytes: w)
                    var srcF = vImage_Buffer(
                        data: fRaw.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w),
                        rowBytes: w * MemoryLayout<Float>.size)
                    var dst = vImage_Buffer(
                        data: oRaw.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w),
                        rowBytes: w * MemoryLayout<Float>.size)
                    let c = vImageConvert_Planar8toPlanarF(&src8, &srcF, 255, 0, vImage_Flags(kvImageNoFlags))
                    if c != kvImageNoError { return c }
                    return vImageConvolve_PlanarF(
                        &srcF, &dst, nil, 0, 0, kernel, 3, 3, 0, vImage_Flags(kvImageEdgeExtend))
                }
            }
        }
        guard status == kvImageNoError else { return 0 }

        var mean: Float = 0, meanSquare: Float = 0
        vDSP_meanv(out, 1, &mean, vDSP_Length(count))
        vDSP_measqv(out, 1, &meanSquare, vDSP_Length(count))
        // Пиксели в шкале 0...255 (как у классического variance-of-Laplacian).
        return max(0, Double(meanSquare - mean * mean))
    }

    public static func featurePrint(_ image: CGImage) throws -> Data {
        let request = VNGenerateImageFeaturePrintRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let obs = request.results?.first else { throw AnalysisError.noResult }
        return try NSKeyedArchiver.archivedData(withRootObject: obs, requiringSecureCoding: true)
    }

    private static func decodePrint(_ data: Data) throws -> VNFeaturePrintObservation {
        guard let obs = try NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data)
        else { throw AnalysisError.badFeaturePrint }
        return obs
    }

    public static func distance(_ a: Data, _ b: Data) throws -> Float {
        var d: Float = 0
        try decodePrint(a).computeDistance(&d, to: decodePrint(b))
        return d
    }

    public static func aesthetics(_ image: CGImage) async throws -> (overall: Float, isUtility: Bool) {
        let request = VNCalculateImageAestheticsScoresRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let obs = request.results?.first else { throw AnalysisError.noResult }
        return (obs.overallScore, obs.isUtility)
    }

    public static func analyze(_ image: CGImage) async throws -> PhotoAnalysis {
        let print = try featurePrint(image)
        let aes = try await aesthetics(image)
        return PhotoAnalysis(
            dHash: dHash(image), featurePrint: print, blurVariance: blurVariance(image),
            overallScore: aes.overall, isUtility: aes.isUtility)
    }
}
