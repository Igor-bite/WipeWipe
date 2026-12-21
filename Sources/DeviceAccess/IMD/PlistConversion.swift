import CLibIMobileDevice
import Foundation
import WipeCore

/// Преобразует plist_t в Swift-значения: словарь, массив, String, Bool, Int64, Double, Data, Date.
func swiftValue(_ node: plist_t?) -> Any? {
    guard let p = node else { return nil }
    switch plist_get_node_type(p) {
    case PLIST_BOOLEAN:
        var v: UInt8 = 0
        plist_get_bool_val(p, &v)
        return v != 0
    case PLIST_INT:
        if plist_int_val_is_negative(p) != 0 {
            var v: Int64 = 0
            plist_get_int_val(p, &v)
            return v
        }
        var v: UInt64 = 0
        plist_get_uint_val(p, &v)
        return Int64(truncatingIfNeeded: v)
    case PLIST_REAL:
        var v = 0.0
        plist_get_real_val(p, &v)
        return v
    case PLIST_STRING, PLIST_KEY:
        var s: UnsafeMutablePointer<CChar>?
        plist_get_string_val(p, &s)
        guard let s else { return nil }
        defer { plist_mem_free(s) }
        return String(cString: s)
    case PLIST_DATA:
        var len: UInt64 = 0
        guard let ptr = plist_get_data_ptr(p, &len) else { return Data() }
        return Data(bytes: ptr, count: Int(len))
    case PLIST_DATE:
        var sec: Int64 = 0
        plist_get_unix_date_val(p, &sec)
        return Date(timeIntervalSince1970: TimeInterval(sec))
    case PLIST_ARRAY:
        let n = plist_array_get_size(p)
        return (0..<n).compactMap { i in plist_array_get_item(p, i).flatMap { swiftValue($0) } }
    case PLIST_DICT:
        var result: [String: Any] = [:]
        var iter: plist_dict_iter?
        plist_dict_new_iter(p, &iter)
        defer { if let iter { free(iter) } }
        while true {
            var key: UnsafeMutablePointer<CChar>?
            var val: plist_t?
            plist_dict_next_item(p, iter, &key, &val)
            guard let key else { break }
            defer { plist_mem_free(key) }
            if let val, let converted = swiftValue(val) {
                result[String(cString: key)] = converted
            }
        }
        return result
    default:
        return nil
    }
}

private func int64Value(_ v: Any?) -> Int64? {
    switch v {
    case let i as Int64: return i
    case let i as Int: return Int64(i)
    case let d as Double: return clampedInt64(d)
    default: return nil
    }
}

/// Без trap: NaN и бесконечность → nil, за пределами Int64 → граница, дробная часть отбрасывается.
private func clampedInt64(_ d: Double) -> Int64? {
    guard d.isFinite else { return nil }
    if let exact = Int64(exactly: d.rounded(.towardZero)) { return exact }
    return d < 0 ? .min : .max
}

func storageInfo(from dict: [String: Any]) throws -> StorageInfo {
    guard let total = int64Value(dict["TotalDiskCapacity"]),
          let available = int64Value(dict["AmountDataAvailable"]) ?? int64Value(dict["TotalDataAvailable"])
    else { throw DeviceError.service("disk_usage") }
    return StorageInfo(totalBytes: total, availableBytes: available)
}
