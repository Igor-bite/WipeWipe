import CLibIMobileDevice
import Dispatch
import Foundation
import WipeCore

/// Мост к libimobiledevice. Блокирующие C-вызовы выполняются на собственной serial-очереди, не на main.
public actor IMDBridge: DeviceBridging {
    private let queue = DispatchSerialQueue(label: "wipewipe.imd")

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    public init() {}

    public func listUDIDs() async throws -> [String] {
        var list: UnsafeMutablePointer<idevice_info_t?>?
        var count: Int32 = 0
        let err = idevice_get_device_list_extended(&list, &count)
        if err == IDEVICE_E_NO_DEVICE { return [] }
        guard err == IDEVICE_E_SUCCESS else { throw mapIdevice(err) }
        guard let list else { return [] }
        defer { idevice_device_list_extended_free(list) }
        var result: [String] = []
        for i in 0..<Int(count) {
            guard let info = list[i], info.pointee.conn_type == CONNECTION_USBMUXD,
                  let udid = info.pointee.udid else { continue }
            result.append(String(cString: udid))
        }
        return result
    }

    public func info(udid: String) async throws -> DeviceInfo {
        let dict = try lockdownDictionary(udid: udid, domain: nil)
        guard let name = dict["DeviceName"] as? String,
              let type = dict["ProductType"] as? String,
              let version = dict["ProductVersion"] as? String
        else { throw DeviceError.service("device_info") }
        return DeviceInfo(udid: udid, name: name, productType: type, iosVersion: version)
    }

    public func requestPairing(udid: String) async throws {
        var device: idevice_t?
        let derr = idevice_new_with_options(&device, udid, IDEVICE_LOOKUP_USBMUX)
        guard derr == IDEVICE_E_SUCCESS, let device else { throw mapIdevice(derr) }
        defer { idevice_free(device) }
        var client: lockdownd_client_t?
        let cerr = lockdownd_client_new(device, &client, "WipeWipe")
        guard cerr == LOCKDOWN_E_SUCCESS, let client else { throw mapLockdown(cerr) }
        defer { lockdownd_client_free(client) }
        let perr = lockdownd_pair(client, nil)
        guard perr == LOCKDOWN_E_SUCCESS else { throw mapLockdown(perr) }
    }

    public func storage(udid: String) async throws -> StorageInfo {
        try storageInfo(from: try lockdownDictionary(udid: udid, domain: "com.apple.disk_usage"))
    }

    public func mediaReadOnly(udid: String) async throws -> any ReadOnlyRemoteFileSystem {
        try AFCReadOnly(udid: udid)
    }

    public func appDocuments(udid: String, bundleID: String) async throws -> any RemoteFileSystem {
        try AFCReadWrite(udid: udid, bundleID: bundleID)
    }

    public func listApps(udid: String) async throws -> [AppInfo] {
        let device = try openDevice(udid: udid)
        defer { idevice_free(device) }
        return try InstProxyClient(device: device).browseUserApps()
    }

    public func uninstallApp(udid: String, bundleID: String) async throws {
        guard isValidBundleID(bundleID) else { throw DeviceError.service("uninstall:invalid_bundle_id") }
        let device = try openDevice(udid: udid)
        defer { idevice_free(device) }
        try InstProxyClient(device: device).uninstall(bundleID: bundleID)
    }

    public func appIcon(udid: String, bundleID: String) async throws -> Data? {
        guard isValidBundleID(bundleID) else { return nil }
        var device: idevice_t?
        guard idevice_new_with_options(&device, udid, IDEVICE_LOOKUP_USBMUX) == IDEVICE_E_SUCCESS, let device else {
            return nil
        }
        defer { idevice_free(device) }
        return springboardIcon(device: device, bundleID: bundleID)
    }

    private func openDevice(udid: String) throws -> idevice_t {
        var device: idevice_t?
        let derr = idevice_new_with_options(&device, udid, IDEVICE_LOOKUP_USBMUX)
        guard derr == IDEVICE_E_SUCCESS, let device else { throw mapIdevice(derr) }
        return device
    }

    /// Сырой словарь домена `com.apple.disk_usage`, строками `ключ = значение` (для wipe-probe disk-usage).
    public func rawDiskUsage(udid: String) async throws -> String {
        let dict = try lockdownDictionary(udid: udid, domain: "com.apple.disk_usage")
        return dict.keys.sorted().map { "\($0) = \(dict[$0]!)" }.joined(separator: "\n")
    }

    private func lockdownDictionary(udid: String, domain: String?) throws -> [String: Any] {
        var device: idevice_t?
        let derr = idevice_new_with_options(&device, udid, IDEVICE_LOOKUP_USBMUX)
        guard derr == IDEVICE_E_SUCCESS, let device else { throw mapIdevice(derr) }
        defer { idevice_free(device) }
        var client: lockdownd_client_t?
        let cerr = lockdownd_client_new_with_handshake(device, &client, "WipeWipe")
        guard cerr == LOCKDOWN_E_SUCCESS, let client else { throw mapLockdown(cerr) }
        defer { lockdownd_client_free(client) }
        var value: plist_t?
        let gerr = lockdownd_get_value(client, domain, nil, &value)
        guard gerr == LOCKDOWN_E_SUCCESS, let value else { throw mapLockdown(gerr) }
        defer { plist_free(value) }
        return (swiftValue(value) as? [String: Any]) ?? [:]
    }
}
