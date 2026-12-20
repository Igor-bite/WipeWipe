import Testing
import CLibIMobileDevice
import WipeCore
@testable import DeviceAccess

@Test func lockdownErrorMapping() {
    #expect(mapLockdown(LOCKDOWN_E_PASSWORD_PROTECTED) == .locked)
    #expect(mapLockdown(LOCKDOWN_E_PAIRING_DIALOG_RESPONSE_PENDING) == .pairingPending)
    #expect(mapLockdown(LOCKDOWN_E_INVALID_HOST_ID) == .notTrusted)
    #expect(mapLockdown(LOCKDOWN_E_USER_DENIED_PAIRING) == .notTrusted)
    #expect(mapLockdown(LOCKDOWN_E_MUX_ERROR) == .disconnected)
    #expect(mapLockdown(LOCKDOWN_E_UNKNOWN_ERROR) == .service("lockdown:-256"))
}

@Test func ideviceErrorMapping() {
    #expect(mapIdevice(IDEVICE_E_NO_DEVICE) == .notFound)
    #expect(mapIdevice(IDEVICE_E_SSL_ERROR) == .disconnected)
    #expect(mapIdevice(IDEVICE_E_CONNREFUSED) == .disconnected)
    #expect(mapIdevice(IDEVICE_E_TIMEOUT) == .disconnected)
    #expect(mapIdevice(IDEVICE_E_UNKNOWN_ERROR) == .service("idevice:-2"))
}

@Test func storageFromDiskUsage() throws {
    let s = try storageInfo(from: ["TotalDiskCapacity": Int64(128_000_000_000), "AmountDataAvailable": Int64(9_400_000_000)])
    #expect(s == StorageInfo(totalBytes: 128_000_000_000, availableBytes: 9_400_000_000))
    let fallback = try storageInfo(from: ["TotalDiskCapacity": Int64(100), "TotalDataAvailable": Int64(7)])
    #expect(fallback.availableBytes == 7)
    #expect(throws: DeviceError.service("disk_usage")) { try storageInfo(from: [:]) }
}
