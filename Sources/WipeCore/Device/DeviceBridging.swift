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
}
