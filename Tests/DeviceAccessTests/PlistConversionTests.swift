import Testing
import CLibIMobileDevice
import Foundation
import WipeCore
@testable import DeviceAccess

@Test func plistDictRoundTrip() {
    let p = plist_new_dict()!
    plist_dict_set_item(p, "K", plist_new_uint(42)!)
    #expect((swiftValue(p) as? [String: Any])?["K"] as? Int64 == 42)
    plist_free(p)
}

@Test func plistNestedAndScalarTypes() {
    let arr = plist_new_array()!
    plist_array_append_item(arr, plist_new_string("x")!)
    plist_array_append_item(arr, plist_new_bool(1)!)
    plist_array_append_item(arr, plist_new_int(-5)!)
    plist_array_append_item(arr, plist_new_real(1.5)!)
    plist_array_append_item(arr, plist_new_data("ab", 2)!)
    plist_array_append_item(arr, plist_new_unix_date(978_307_210)!)
    let d = plist_new_dict()!
    plist_dict_set_item(d, "A", arr)
    let v = swiftValue(d) as? [String: Any]
    let a = (v?["A"] as? [Any]) ?? []
    #expect(a.count == 6)
    let str = a[0] as? String
    let flag = a[1] as? Bool
    let neg = a[2] as? Int64
    let real = a[3] as? Double
    let data = a[4] as? Data
    let date = a[5] as? Date
    #expect(str == "x")
    #expect(flag == true)
    #expect(neg == -5)
    #expect(real == 1.5)
    #expect(data == Data("ab".utf8))
    #expect(date == Date(timeIntervalSince1970: 978_307_210))
    plist_free(d)
}

// Финальное ревью (M15): вещественные размеры не роняют процесс (NaN, бесконечность, переполнение).
@Test func storageInfoRejectsNaNAndInfinity() {
    for bad in [Double.nan, .infinity, -.infinity] {
        #expect(throws: DeviceError.service("disk_usage")) {
            try storageInfo(from: ["TotalDiskCapacity": bad, "AmountDataAvailable": Int64(1)])
        }
        #expect(throws: DeviceError.service("disk_usage")) {
            try storageInfo(from: ["TotalDiskCapacity": Int64(1), "AmountDataAvailable": bad])
        }
    }
}

@Test func storageInfoClampsOverflowAndTruncatesFractions() throws {
    let huge = try storageInfo(from: ["TotalDiskCapacity": 1e30, "AmountDataAvailable": -1e30])
    #expect(huge.totalBytes == Int64.max)
    #expect(huge.availableBytes == Int64.min)
    let normal = try storageInfo(from: ["TotalDiskCapacity": 128e9, "AmountDataAvailable": 1.9])
    #expect(normal.totalBytes == 128_000_000_000)
    #expect(normal.availableBytes == 1)
}
