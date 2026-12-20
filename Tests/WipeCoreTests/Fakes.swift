import WipeCore

final class FakeBridge: DeviceBridging, @unchecked Sendable {
    var udids: [String] = []
    var infoResult: Result<DeviceInfo, DeviceError> = .failure(.notFound)
    var pairingResult: Result<Void, DeviceError> = .success(())
    var storageResult: Result<StorageInfo, DeviceError> = .failure(.notFound)

    func listUDIDs() async throws -> [String] { udids }
    func info(udid: String) async throws -> DeviceInfo { try infoResult.get() }
    func requestPairing(udid: String) async throws { try pairingResult.get() }
    func storage(udid: String) async throws -> StorageInfo { try storageResult.get() }
}
