import Foundation
import Testing
@testable import WipeCore

struct JournalStoreTests {
    @Test func journalTotalsAndPending() throws {
        let j = try JournalStore.inMemory()
        _ = try j.insert(.fixture(identifier: "a", bytes: 100, outcome: .freed)); _ = try j.insert(.fixture(identifier: "b", bytes: 40, outcome: .pendingRecentlyDeleted))
        #expect(try j.totals() == JournalTotals(freed: 100, pending: 40))
        try j.markPendingFreed(olderThan: nil); #expect(try j.totals() == JournalTotals(freed: 140, pending: 0))
        try j.recordArchived(sha256: "ab", path: "/x"); #expect(try j.archivedPath(sha256: "ab") == "/x")
    }

    @Test func archivedPathMissingIsNil() throws {
        #expect(try JournalStore.inMemory().archivedPath(sha256: "zz") == nil)
    }

    @Test func insertAssignsIdAndRoundTrips() throws {
        let j = try JournalStore.inMemory()
        let saved = try j.insert(.fixture(kind: .app, identifier: "com.x", name: "X", bytes: 7, copyPath: "/c", sha256: "h", outcome: .deleting, note: "n"))
        #expect(saved.id != nil)
        #expect(try j.all() == [saved])
    }

    @Test func updateChangesOutcomeAndNote() throws {
        let j = try JournalStore.inMemory()
        let e = try j.insert(.fixture(outcome: .deleting))
        try j.update(id: e.id!, outcome: .failed, note: "boom")
        let got = try j.all()[0]
        #expect(got.outcome == .failed && got.note == "boom")
    }

    @Test func allNewestFirstThenIdDesc() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        let old = try j.insert(.fixture(name: "old", date: t))
        let a = try j.insert(.fixture(name: "a", date: t.addingTimeInterval(10)))
        let b = try j.insert(.fixture(name: "b", date: t.addingTimeInterval(10)))
        #expect(try j.all().map(\.name) == [b.name, a.name, old.name])
    }

    @Test func markPendingFreedOlderThan() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try j.insert(.fixture(identifier: "a", bytes: 10, date: t, outcome: .pendingRecentlyDeleted))
        _ = try j.insert(.fixture(identifier: "b", bytes: 20, date: t.addingTimeInterval(100), outcome: .pendingRecentlyDeleted))
        try j.markPendingFreed(olderThan: t.addingTimeInterval(50))
        #expect(try j.totals() == JournalTotals(freed: 10, pending: 20))
    }

    @Test func fileBackedCreatesParentAndPersists() throws {
        let url = tmpDir().appending(path: "nested/dir/journal.sqlite")
        do {
            let j = try JournalStore(url: url)
            _ = try j.insert(.fixture(bytes: 5, outcome: .freed))
            try j.recordArchived(sha256: "k", path: "/p")
        }
        let again = try JournalStore(url: url)
        #expect(try again.totals() == JournalTotals(freed: 5, pending: 0))
        #expect(try again.archivedPath(sha256: "k") == "/p")
    }
}

struct JournalReconcileTests {
    @Test func reconcileInterruptedMarksDeletingAsFailed() throws {
        let j = try JournalStore.inMemory()
        _ = try j.insert(.fixture(identifier: "a", outcome: .deleting))
        _ = try j.insert(.fixture(identifier: "b", outcome: .deleting))
        _ = try j.insert(.fixture(identifier: "c", outcome: .freed))
        let n = try j.reconcileInterrupted(note: "прервано")
        #expect(n == 2)
        let all = try j.all()
        #expect(all.filter { $0.outcome == .failed }.count == 2)
        #expect(all.filter { $0.outcome == .failed }.allSatisfy { $0.note == "прервано" })
        #expect(all.first { $0.identifier == "c" }?.outcome == .freed)
        #expect(try j.reconcileInterrupted(note: "прервано") == 0)
    }

    @Test func totalsCountsLatestRowPerIdentifierOnce() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t, outcome: .pendingRecentlyDeleted))
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t.addingTimeInterval(5), outcome: .pendingRecentlyDeleted))
        #expect(try j.totals() == JournalTotals(freed: 0, pending: 40))
    }

    @Test func totalsPendingThenFreedCountsAsFreedOnly() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t, outcome: .pendingRecentlyDeleted))
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t.addingTimeInterval(5), outcome: .freed))
        #expect(try j.totals() == JournalTotals(freed: 40, pending: 0))
    }

    @Test func totalsKeyIncludesKindAndTieBreaksById() throws {
        let j = try JournalStore.inMemory()
        _ = try j.insert(.fixture(kind: .photo, identifier: "x", bytes: 10, outcome: .freed))
        _ = try j.insert(.fixture(kind: .app, identifier: "x", bytes: 5, outcome: .freed))
        _ = try j.insert(.fixture(kind: .photo, identifier: "y", bytes: 7, outcome: .failed))
        _ = try j.insert(.fixture(kind: .photo, identifier: "y", bytes: 7, outcome: .freed))
        #expect(try j.totals() == JournalTotals(freed: 22, pending: 0))
    }
}

struct JournalTotalsFinalRowsTests {
    @Test func freedThenLaterFailedStaysFreed() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t, outcome: .freed))
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t.addingTimeInterval(5), outcome: .failed))
        #expect(try j.totals() == JournalTotals(freed: 40, pending: 0))
    }

    @Test func pendingThenLaterExportedOnlyStaysPending() throws {
        let j = try JournalStore.inMemory()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t, outcome: .pendingRecentlyDeleted))
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t.addingTimeInterval(5), outcome: .exportedOnly))
        _ = try j.insert(.fixture(identifier: "x", bytes: 40, date: t.addingTimeInterval(6), outcome: .deleting))
        #expect(try j.totals() == JournalTotals(freed: 0, pending: 40))
    }
}
