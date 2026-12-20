import Foundation

public struct AnalysisConfig: Sendable {
    public var analysisMaxPixel = 768
    public var similarDistance: Float = 0.5
    public var similarTimeWindow: TimeInterval = 120
    public var blurVarianceThreshold: Double = 100
    public var largeVideoBytes: Int64 = 200_000_000
    public static let `default` = AnalysisConfig()

    public init() {}
}

public struct PhotoAnalysis: Codable, Sendable, Equatable {
    public let dHash: UInt64
    public let featurePrint: Data
    public let blurVariance: Double
    public let overallScore: Float
    public let isUtility: Bool
    /// `ImagePrimitives.analysisVersion` на момент анализа; у старых записей без поля — 0.
    public let version: Int

    public init(
        dHash: UInt64, featurePrint: Data, blurVariance: Double, overallScore: Float, isUtility: Bool,
        version: Int = ImagePrimitives.analysisVersion
    ) {
        self.version = version
        self.dHash = dHash
        self.featurePrint = featurePrint
        self.blurVariance = blurVariance
        self.overallScore = overallScore
        self.isUtility = isUtility
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dHash = try c.decode(UInt64.self, forKey: .dHash)
        featurePrint = try c.decode(Data.self, forKey: .featurePrint)
        blurVariance = try c.decode(Double.self, forKey: .blurVariance)
        overallScore = try c.decode(Float.self, forKey: .overallScore)
        isUtility = try c.decode(Bool.self, forKey: .isUtility)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
    }
}
