import CoreGraphics
import Foundation
import Testing

@testable import WipeCore

struct ImagePrimitivesTests {
    @Test func dHashEqualForSameImage() {
        let a = TestImages.gradient()
        #expect(ImagePrimitives.dHash(a) == ImagePrimitives.dHash(TestImages.gradient()))
    }

    @Test func dHashDiffersForDifferentImage() {
        #expect(ImagePrimitives.dHash(TestImages.gradient()) != ImagePrimitives.dHash(TestImages.checkerboard()))
    }

    @Test func dHashOfReversedGradientIsAllOnes() {
        #expect(ImagePrimitives.dHash(TestImages.gradient(reversed: true)) == UInt64.max)
        #expect(ImagePrimitives.dHash(TestImages.gradient()) == 0)
    }

    @Test func dHashExactBitsForKnownPixels() {
        var px = [UInt8](repeating: 0, count: 9 * 8)
        px[0 * 9 + 0] = 255  // строка 0: левый ярче правого в колонке 0 → бит 0
        px[3 * 9 + 7] = 255  // строка 3: колонка 7 → бит 31
        px[5 * 9 + 1] = 200  // строка 5: колонка 1 → бит 41
        let expected: UInt64 = 1 | (1 << 31) | (1 << 41)
        #expect(ImagePrimitives.dHash(TestImages.gray(width: 9, height: 8, px)) == expected)
    }

    @Test func dHashTreatsTransparentAsWhite() {
        let img = TestImages.halfTransparent(width: 9, height: 8, transparentColumns: 4)
        #expect(ImagePrimitives.dHash(img) == 0x0808_0808_0808_0808)
    }

    @Test func blurVarianceOfThinSharpStripIsPositive() {
        #expect(ImagePrimitives.blurVariance(TestImages.stripes(width: 5000, height: 4)) > 0)
    }

    @Test func analysisIsStampedWithCurrentVersion() async throws {
        let a = try await ImagePrimitives.analyze(TestImages.scene(seed: 3))
        #expect(a.version == ImagePrimitives.analysisVersion)
    }

    @Test func dHashSurvivesDegenerateSizes() {
        _ = ImagePrimitives.dHash(TestImages.solid(width: 1, height: 64))
        _ = ImagePrimitives.dHash(TestImages.solid(width: 64, height: 1))
        _ = ImagePrimitives.dHash(TestImages.solid(width: 1, height: 1))
        #expect(ImagePrimitives.dHash(TestImages.solid(width: 40, height: 40)) == 0)
    }

    @Test func blurVarianceSurvivesTinyImages() {
        #expect(ImagePrimitives.blurVariance(TestImages.solid(width: 1, height: 1)) == 0)
        #expect(ImagePrimitives.blurVariance(TestImages.solid(width: 2, height: 2)) == 0)
    }

    @Test func blurLowerForBlurred() {
        let sharp = TestImages.checkerboard(), soft = TestImages.blurred(sharp, radius: 8)
        #expect(ImagePrimitives.blurVariance(soft) < ImagePrimitives.blurVariance(sharp) / 4)
    }

    @Test func featurePrintCloserForNearCopy() throws {
        let a = try ImagePrimitives.featurePrint(TestImages.scene(seed: 1))
        let near = try ImagePrimitives.featurePrint(TestImages.scene(seed: 1, jitter: 2))
        let far = try ImagePrimitives.featurePrint(TestImages.scene(seed: 99))
        #expect(try ImagePrimitives.distance(a, near) < ImagePrimitives.distance(a, far))
    }

    @Test func aestheticsInRange() async throws {
        let r = try await ImagePrimitives.aesthetics(TestImages.scene(seed: 1))
        #expect((-1...1).contains(r.overall))
    }

    @Test func analyzeCombinesPrimitives() async throws {
        let img = TestImages.scene(seed: 3)
        let a = try await ImagePrimitives.analyze(img)
        #expect(a.dHash == ImagePrimitives.dHash(img))
        #expect(a.blurVariance == ImagePrimitives.blurVariance(img))
        #expect(!a.featurePrint.isEmpty)
    }
}
