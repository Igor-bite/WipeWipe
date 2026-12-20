import CLibIMobileDevice
import Foundation

/// PNG-иконка приложения через sbservices; любой сбой — nil (иконка необязательна).
func springboardIcon(device: idevice_t, bundleID: String) -> Data? {
    var client: sbservices_client_t?
    guard sbservices_client_start_service(device, &client, "WipeWipe") == SBSERVICES_E_SUCCESS, let client else {
        return nil
    }
    defer { sbservices_client_free(client) }
    var bytes: UnsafeMutablePointer<CChar>?
    var size: UInt64 = 0
    guard sbservices_get_icon_pngdata(client, bundleID, &bytes, &size) == SBSERVICES_E_SUCCESS, let bytes else {
        return nil
    }
    defer { free(bytes) }
    guard size > 0 else { return nil }
    return Data(bytes: bytes, count: Int(size))
}
