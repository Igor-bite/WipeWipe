import AppKit
import Foundation
import WipeCore

/// Сводка операции над приложениями для alert'а.
struct AppOperationResult: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

extension AppModel {
    /// Без журнала удаление недоступно: каждое удаление должно быть записано.
    var appOperationsUnavailableReason: String? {
        journal == nil ? RussianCopy.journalUnavailable : nil
    }

    /// Загружает список, если для текущего iPhone он ещё не загружен (и не грузится).
    func loadAppsIfNeeded() async {
        guard let udid = deviceInfo?.udid, appsUDID != udid, !appsLoading else { return }
        await loadApps()
    }

    /// Перечитывает список приложений; `appBytes` = сумма `totalBytes` после успешной загрузки.
    func loadApps() async {
        guard let udid = deviceInfo?.udid, !appsLoading else { return }
        appsLoading = true
        defer { appsLoading = false }
        do {
            let list = try await bridge.listApps(udid: udid)
            guard deviceInfo?.udid == udid else { return }
            apps = list
            appsUDID = udid
            appBytes = list.reduce(0) { $0 + $1.totalBytes }
            appsError = nil
        } catch is CancellationError {
            return
        } catch {
            guard deviceInfo?.udid == udid else { return }
            appsError = "Не удалось прочитать приложения: \(RussianCopy.operationError(error))"
        }
    }

    /// Удаляет снимок выбранных приложений по одному (с записью в журнал), затем перечитывает список.
    /// Только на iPhone `udid`, для которого удаление подтвердили: подключён другой — отказ.
    func uninstallApps(_ chosen: [AppInfo], udid: String) {
        guard appOperation == nil, photoOperation == nil else { return }
        guard let journal else {
            appOperationResult = AppOperationResult(
                title: "Удаление", message: appOperationsUnavailableReason ?? "iPhone не готов")
            return
        }
        if let reason = RussianCopy.deviceChangedReason(confirmedUDID: udid, currentUDID: deviceInfo?.udid) {
            appOperationResult = AppOperationResult(title: "Удаление", message: reason)
            return
        }
        let uninstaller = AppUninstaller(bridge: bridge, udid: udid, journal: journal)
        appOperation = "Удаляю приложения"
        appTask = Task {
            let report = await uninstaller.uninstall(chosen)
            await Task { await loadApps() }.value   // свежая задача: отмена не должна ломать перечитывание
            await refreshJournal()
            refreshStorageInBackground()   // «свободно» и полоса обзора после операции
            appOperation = nil
            appTask = nil
            appOperationResult = AppOperationResult(title: "Удаление", message: RussianCopy.uninstallSummary(report))
        }
    }

    func cancelAppOperation() {
        appTask?.cancel()
    }
}

/// Иконки приложений: ленивая загрузка, не больше 4 запросов к iPhone одновременно, кэш в памяти.
/// Сбой — нет иконки (заглушка), без повторов до смены iPhone.
@MainActor
final class AppIconLoader {
    private let cache = NSCache<NSString, NSImage>()
    private var failed: Set<String> = []
    private let limiter = ConcurrencyLimiter(limit: 4)
    private let bridge: any DeviceBridging

    init(bridge: any DeviceBridging) {
        self.bridge = bridge
    }

    func cached(_ bundleID: String) -> NSImage? {
        cache.object(forKey: bundleID as NSString)
    }

    func load(_ bundleID: String, udid: String) async -> NSImage? {
        if let hit = cached(bundleID) { return hit }
        guard !failed.contains(bundleID) else { return nil }
        let bridge = bridge
        let data = try? await limiter.run { try await bridge.appIcon(udid: udid, bundleID: bundleID) }
        if Task.isCancelled { return nil }
        guard let data, let image = NSImage(data: data) else {
            failed.insert(bundleID)
            return nil
        }
        cache.setObject(image, forKey: bundleID as NSString)
        return image
    }

    func reset() {
        cache.removeAllObjects()
        failed.removeAll()
    }
}
