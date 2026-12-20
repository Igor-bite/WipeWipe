import Foundation

public struct AppUninstallFailure: Sendable, Equatable {
    public let bundleID: String
    public let message: String

    public init(bundleID: String, message: String) {
        self.bundleID = bundleID
        self.message = message
    }
}

public struct AppUninstallReport: Sendable, Equatable {
    /// bundleID удалённых приложений.
    public var deleted: [String] = []
    public var failed: [AppUninstallFailure] = []
    /// Операция прервана отменой (оставшиеся приложения не трогались).
    public var cancelled = false

    public init(deleted: [String] = [], failed: [AppUninstallFailure] = [], cancelled: Bool = false) {
        self.deleted = deleted
        self.failed = failed
        self.cancelled = cancelled
    }
}

/// Удаляет приложения по одному: запись журнала `.deleting` → удаление → `.freed` / `.failed`.
public struct AppUninstaller: Sendable {
    let bridge: any DeviceBridging
    let udid: String
    let journal: JournalStore
    let now: @Sendable () -> Date

    public init(
        bridge: any DeviceBridging, udid: String, journal: JournalStore, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.bridge = bridge
        self.udid = udid
        self.journal = journal
        self.now = now
    }

    public func uninstall(_ apps: [AppInfo]) async -> AppUninstallReport {
        var report = AppUninstallReport()
        for app in apps {
            if Task.isCancelled {
                report.cancelled = true
                break
            }
            // Без записи журнала приложение не удаляем: удаление должно быть прослеживаемым.
            let row: JournalEntry
            do {
                row = try journal.insert(JournalEntry(
                    kind: .app, identifier: app.bundleID, name: app.name, bytes: app.totalBytes, date: now(),
                    outcome: .deleting))
            } catch {
                report.failed.append(AppUninstallFailure(
                    bundleID: app.bundleID, message: RussianCopy.operationError(error)))
                continue
            }
            do {
                try await bridge.uninstallApp(udid: udid, bundleID: app.bundleID)
                try? journal.update(id: row.id!, outcome: .freed, note: nil)
                report.deleted.append(app.bundleID)
            } catch {
                let cancelled = error is CancellationError
                let message = cancelled ? "отменено" : RussianCopy.operationError(error)
                try? journal.update(id: row.id!, outcome: .failed, note: message)
                report.failed.append(AppUninstallFailure(bundleID: app.bundleID, message: message))
                if cancelled {
                    report.cancelled = true
                    break
                }
            }
        }
        if Task.isCancelled { report.cancelled = true }
        return report
    }
}
