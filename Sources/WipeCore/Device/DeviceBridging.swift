import Foundation

public protocol DeviceBridging: Sendable {
    func listUDIDs() async throws -> [String]
    func info(udid: String) async throws -> DeviceInfo
    /// Показывает на телефоне запрос «Доверять этому компьютеру?».
    func requestPairing(udid: String) async throws
    func storage(udid: String) async throws -> StorageInfo
    /// AFC /var/mobile/Media; доступны пути только под "/DCIM".
    func mediaReadOnly(udid: String) async throws -> any ReadOnlyRemoteFileSystem
    /// house_arrest VendDocuments; корень "/Documents".
    func appDocuments(udid: String, bundleID: String) async throws -> any RemoteFileSystem
    /// installation_proxy: пользовательские приложения (ApplicationType=User) с размерами.
    func listApps(udid: String) async throws -> [AppInfo]
    /// instproxy_uninstall; возвращается после завершения удаления.
    func uninstallApp(udid: String, bundleID: String) async throws
    /// sbservices: PNG-иконка; nil, если получить не удалось (никогда не бросает из-за иконки).
    func appIcon(udid: String, bundleID: String) async throws -> Data?
}
