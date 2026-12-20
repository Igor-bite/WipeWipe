import Testing
import WipeCore

struct AppLabelsTests {
    @Test func heavyAndBloated() {
        let big = AppInfo.fixture("big", s: 200_000_000, d: 900_000_000)
        let small = AppInfo.fixture("small", s: 10_000_000, d: 1_000_000)
        #expect(AppLabels.labels(for: big, among: [big, small]).isSuperset(of: [.heavy, .bloated]))
        let many = (0..<20).map { AppInfo.fixture("a\($0)", s: Int64($0) * 1_000_000, d: 0) }
        #expect(!AppLabels.labels(for: many[0], among: many).contains(.heavy))
        #expect(AppLabels.labels(for: many[19], among: many).contains(.heavy))
    }

    @Test func topTenBoundary() {
        let many = (1...20).map { AppInfo.fixture("a\($0)", s: Int64($0) * 1_000_000, d: 0) }
        // Топ-10: a11...a20.
        #expect(AppLabels.labels(for: many[10], among: many).contains(.heavy))
        #expect(!AppLabels.labels(for: many[9], among: many).contains(.heavy))
    }

    @Test func heavyByAbsoluteSize() {
        let huge = AppInfo.fixture("huge", s: 1_000_000_000, d: 0)
        let almost = AppInfo.fixture("almost", s: 999_999_999, d: 0)
        let others = (0..<12).map { AppInfo.fixture("o\($0)", s: 2_000_000_000, d: 0) }
        let all = others + [huge, almost]
        #expect(AppLabels.labels(for: huge, among: all).contains(.heavy))
        #expect(!AppLabels.labels(for: almost, among: all).contains(.heavy))
    }

    @Test func emptyAppIsNeverHeavy() {
        let zero = AppInfo.fixture("zero", s: 0, d: 0)
        #expect(AppLabels.labels(for: zero, among: [zero]).isEmpty)
    }

    @Test func bloatedNeedsBothConditions() {
        // dynamic ≥ 3×static, но меньше 500 МБ.
        let small = AppInfo.fixture("a", s: 1_000_000, d: 499_999_999)
        #expect(!AppLabels.labels(for: small, among: [small]).contains(.bloated))
        // dynamic ≥ 500 МБ, но меньше 3×static.
        let balanced = AppInfo.fixture("b", s: 300_000_000, d: 600_000_000)
        #expect(!AppLabels.labels(for: balanced, among: [balanced]).contains(.bloated))
        // Ровно на границах.
        let edge = AppInfo.fixture("c", s: 100_000_000, d: 500_000_000)
        #expect(AppLabels.labels(for: edge, among: [edge]).contains(.bloated))
    }

    @Test func hasFilesFollowsFileSharing() {
        let a = AppInfo.fixture("a", files: true)
        let b = AppInfo.fixture("b", files: false)
        #expect(AppLabels.labels(for: a, among: [a, b]).contains(.hasFiles))
        #expect(!AppLabels.labels(for: b, among: [a, b]).contains(.hasFiles))
    }

    @Test func totalIsStaticPlusDynamic() {
        #expect(AppInfo.fixture(s: 3, d: 4).totalBytes == 7)
    }
}
