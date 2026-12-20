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

    public init(dHash: UInt64, featurePrint: Data, blurVariance: Double, overallScore: Float, isUtility: Bool) {
        self.dHash = dHash
        self.featurePrint = featurePrint
        self.blurVariance = blurVariance
        self.overallScore = overallScore
        self.isUtility = isUtility
    }
}
