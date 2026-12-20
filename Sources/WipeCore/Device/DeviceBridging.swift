public protocol DeviceBridging: Sendable {
    func listUDIDs() async throws -> [String]
    func info(udid: String) async throws -> DeviceInfo
    /// Показывает на телефоне запрос «Доверять этому компьютеру?».
    func requestPairing(udid: String) async throws
    func storage(udid: String) async throws -> StorageInfo
}
