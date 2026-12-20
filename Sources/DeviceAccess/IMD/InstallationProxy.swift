import CLibIMobileDevice
import Foundation
import WipeCore

private let returnAttributes = [
    "CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "CFBundleShortVersionString",
    "StaticDiskUsage", "DynamicDiskUsage", "UIFileSharingEnabled",
]

/// Только `[A-Za-z0-9.-]`, непустой.
func isValidBundleID(_ id: String) -> Bool {
    !id.isEmpty && id.utf8.allSatisfy {
        ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x2D
    }
}

private func byteCount(_ v: Any?) -> Int64 {
    let n: Int64
    switch v {
    case let i as Int64: n = i
    case let i as UInt64: n = i > UInt64(Int64.max) ? Int64.max : Int64(i)
    case let i as Int: n = Int64(i)
    case let i as UInt: n = i > UInt(Int64.max) ? Int64.max : Int64(i)
    case let d as Double: n = d.isFinite ? Int64(max(-9e18, min(9e18, d))) : 0
    case let n as NSNumber: return max(0, n.int64Value)
    default: return 0
    }
    return max(0, n)
}

private func nonEmptyString(_ v: Any?) -> String? {
    guard let s = v as? String, !s.isEmpty else { return nil }
    return s
}

/// Чистое преобразование ответа `instproxy_browse` в `[AppInfo]`. Записи без bundleID пропускаются;
/// имя — CFBundleDisplayName ?? CFBundleName ?? bundleID; отсутствующие/неверные размеры — 0.
func parseApps(_ raw: [[String: Any]]) -> [AppInfo] {
    raw.compactMap { entry in
        guard let id = nonEmptyString(entry["CFBundleIdentifier"]) else { return nil }
        return AppInfo(
            bundleID: id,
            name: nonEmptyString(entry["CFBundleDisplayName"]) ?? nonEmptyString(entry["CFBundleName"]) ?? id,
            version: nonEmptyString(entry["CFBundleShortVersionString"]) ?? "",
            staticBytes: byteCount(entry["StaticDiskUsage"]),
            dynamicBytes: byteCount(entry["DynamicDiskUsage"]),
            fileSharingEnabled: (entry["UIFileSharingEnabled"] as? Bool) ?? false)
    }
}

/// Владеет `instproxy_client_t`; освобождает его в deinit.
final class InstProxyClient {
    let raw: instproxy_client_t

    init(device: idevice_t) throws {
        var client: instproxy_client_t?
        let err = instproxy_client_start_service(device, &client, "WipeWipe")
        guard err == INSTPROXY_E_SUCCESS, let client else { throw DeviceError.service("instproxy:\(err.rawValue)") }
        raw = client
    }

    deinit { instproxy_client_free(raw) }

    func browseUserApps() throws -> [AppInfo] {
        let options = plist_new_dict()!
        defer { plist_free(options) }
        plist_dict_set_item(options, "ApplicationType", plist_new_string("User"))
        let attrs = plist_new_array()!
        for a in returnAttributes { plist_array_append_item(attrs, plist_new_string(a)) }
        plist_dict_set_item(options, "ReturnAttributes", attrs)
        var result: plist_t?
        let err = instproxy_browse(raw, options, &result)
        guard err == INSTPROXY_E_SUCCESS, let result else { throw DeviceError.service("instproxy:\(err.rawValue)") }
        defer { plist_free(result) }
        let entries = (swiftValue(result) as? [Any]) ?? []
        return parseApps(entries.compactMap { $0 as? [String: Any] })
    }

    /// Без колбэка вызов синхронный: возвращается, когда iPhone закончил удаление.
    func uninstall(bundleID: String) throws {
        let err = instproxy_uninstall(raw, bundleID, nil, nil, nil)
        guard err == INSTPROXY_E_SUCCESS else { throw DeviceError.service("uninstall:\(err.rawValue)") }
    }
}
