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
