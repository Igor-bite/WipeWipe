import CLibIMobileDevice
import Foundation
import WipeCore

/// VendDocuments через house_arrest. Возвращает оба хендла; освобождать: afc, затем house_arrest.
func vendDocuments(device: idevice_t, bundleID: String) throws -> (house_arrest_client_t, afc_client_t) {
    var ha: house_arrest_client_t?
    let herr = house_arrest_client_start_service(device, &ha, "WipeWipe")
    guard herr == HOUSE_ARREST_E_SUCCESS, let ha else {
        throw DeviceError.service("house_arrest:\(herr.rawValue)")
    }
    var ok = false
    defer { if !ok { house_arrest_client_free(ha) } }

    let serr = house_arrest_send_command(ha, "VendDocuments", bundleID)
    guard serr == HOUSE_ARREST_E_SUCCESS else { throw DeviceError.service("house_arrest:\(serr.rawValue)") }
    var result: plist_t?
    let rerr = house_arrest_get_result(ha, &result)
    guard rerr == HOUSE_ARREST_E_SUCCESS, let result else { throw DeviceError.service("house_arrest:\(rerr.rawValue)") }
    defer { plist_free(result) }
    try checkVendResult(result)

    var afc: afc_client_t?
    let aerr = afc_client_new_from_house_arrest_client(ha, &afc)
    guard aerr == AFC_E_SUCCESS, let afc else { throw mapAFC(aerr) }
    ok = true
    return (ha, afc)
}

private func checkVendResult(_ result: plist_t) throws {
    if let node = plist_dict_get_item(result, "Error") {
        var cstr: UnsafeMutablePointer<CChar>?
        plist_get_string_val(node, &cstr)
        let message = cstr.map { String(cString: $0) } ?? "unknown"
        if let cstr { free(cstr) }
        throw DeviceError.service(message)
    }
    var status: UnsafeMutablePointer<CChar>?
    if let node = plist_dict_get_item(result, "Status") { plist_get_string_val(node, &status) }
    defer { if let status { free(status) } }
    guard let status, String(cString: status) == "Complete" else {
        throw DeviceError.service("house_arrest: unexpected status")
    }
}
