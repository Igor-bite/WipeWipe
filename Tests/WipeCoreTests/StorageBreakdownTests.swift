import Testing
@testable import WipeCore

struct StorageBreakdownTests {
    @Test func breakdownOtherNeverNegative() {
        let s = StorageInfo(totalBytes: 100, availableBytes: 10)
        #expect(makeBreakdown(storage: s, photoBytes: 50, appBytes: 30, pending: 5).other == 10)
        #expect(makeBreakdown(storage: s, photoBytes: 80, appBytes: 30, pending: 0).other == 0)
    }

    @Test func breakdownPassesValuesThrough() {
        let b = makeBreakdown(storage: StorageInfo(totalBytes: 100, availableBytes: 10), photoBytes: 50, appBytes: 30, pending: 5)
        #expect(b == StorageBreakdown(total: 100, free: 10, photos: 50, apps: 30, other: 10, pendingRecentlyDeleted: 5))
    }
}
