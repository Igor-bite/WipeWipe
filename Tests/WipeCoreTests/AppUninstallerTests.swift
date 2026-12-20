import Foundation
import Testing
import WipeCore

struct AppUninstallerTests {
    private func make(
        _ bridge: FakeBridge = FakeBridge(), journal: JournalStore? = nil
    ) throws -> (AppUninstaller, FakeBridge, JournalStore) {
        let journal = try journal ?? JournalStore.inMemory()
        return (AppUninstaller(bridge: bridge, udid: "U", journal: journal), bridge, journal)
    }

    @Test func successJournalsEachAppInOrder() async throws {
        let (u, bridge, journal) = try make()
        let apps = [
            AppInfo.fixture("com.a", name: "Алфа", s: 10, d: 5), AppInfo.fixture("com.b", name: "Бета", s: 1, d: 2),
        ]
        let report = await u.uninstall(apps)
        #expect(report.deleted == ["com.a", "com.b"])
        #expect(report.failed.isEmpty)
        #expect(bridge.uninstallCalls == ["com.a", "com.b"])
        let rows = try journal.all().sorted { $0.identifier < $1.identifier }
        #expect(rows.map(\.kind) == [.app, .app])
        #expect(rows.map(\.outcome) == [.freed, .freed])
        #expect(rows.map(\.name) == ["Алфа", "Бета"])
        #expect(rows.map(\.bytes) == [15, 3])
        #expect(try journal.totals().freed == 18)
    }

    @Test func rowIsDeletingWhileUninstallRuns() async throws {
        let journal = try JournalStore.inMemory()
        let bridge = FakeBridge()
        let seen = NSLock()
        nonisolated(unsafe) var outcomes: [Outcome] = []
        bridge.onUninstall = { _ in
            seen.withLock { outcomes = ((try? journal.all()) ?? []).map(\.outcome) }
        }
        let (u, _, _) = try make(bridge, journal: journal)
        _ = await u.uninstall([.fixture("com.a")])
        #expect(seen.withLock { outcomes } == [.deleting])
    }

    @Test func failureDoesNotStopOthers() async throws {
        let bridge = FakeBridge()
        bridge.uninstallErrors["com.b"] = DeviceError.service("uninstall:-5")
        let (u, _, journal) = try make(bridge)
        let report = await u.uninstall([.fixture("com.a"), .fixture("com.b"), .fixture("com.c")])
        #expect(report.deleted == ["com.a", "com.c"])
        #expect(report.failed.map(\.bundleID) == ["com.b"])
        #expect(bridge.uninstallCalls == ["com.a", "com.b", "com.c"])
        let rows = Dictionary(uniqueKeysWithValues: try journal.all().map { ($0.identifier, $0) })
        #expect(rows["com.a"]?.outcome == .freed)
        #expect(rows["com.c"]?.outcome == .freed)
        #expect(rows["com.b"]?.outcome == .failed)
        #expect(rows["com.b"]?.note == RussianCopy.operationError(DeviceError.service("uninstall:-5")))
        #expect(report.failed.first?.message == rows["com.b"]?.note)
        #expect(try journal.totals().freed == 2_000)
    }

    @Test func cancellationBetweenAppsLeavesRestUnjournaled() async throws {
        let bridge = FakeBridge()
        // Отмена приходит, пока удаляется первое приложение; оно завершается успешно (C-вызов не прерывается).
        bridge.onUninstall = { id in if id == "com.a" { withUnsafeCurrentTask { $0?.cancel() } } }
        let (u, _, journal) = try make(bridge)
        let report = await Task { await u.uninstall([.fixture("com.a"), .fixture("com.b"), .fixture("com.c")]) }.value
        #expect(report.deleted == ["com.a"])
        #expect(report.failed.isEmpty)
        #expect(report.cancelled)
        #expect(bridge.uninstallCalls == ["com.a"])
        #expect(try journal.all().map(\.identifier) == ["com.a"])
    }

    @Test func cancellationDuringUninstallMarksCurrentRowFailed() async throws {
        let bridge = FakeBridge()
        bridge.uninstallErrors["com.b"] = CancellationError()
        let (u, _, journal) = try make(bridge)
        let report = await u.uninstall([.fixture("com.a"), .fixture("com.b"), .fixture("com.c")])
        #expect(report.deleted == ["com.a"])
        #expect(report.failed.map(\.bundleID) == ["com.b"])
        #expect(report.cancelled)
        let rows = Dictionary(uniqueKeysWithValues: try journal.all().map { ($0.identifier, $0) })
        #expect(rows["com.b"]?.outcome == .failed)
        #expect(rows["com.b"]?.note == "отменено")
        #expect(rows["com.c"] == nil)
        #expect(bridge.uninstallCalls == ["com.a", "com.b"])
    }

    @Test func alreadyCancelledStartsNothing() async throws {
        let (u, bridge, journal) = try make()
        let report = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await u.uninstall([.fixture("com.a")])
        }.value
        #expect(report.deleted.isEmpty && report.failed.isEmpty && report.cancelled)
        #expect(bridge.uninstallCalls.isEmpty)
        #expect(try journal.all().isEmpty)
    }
}
