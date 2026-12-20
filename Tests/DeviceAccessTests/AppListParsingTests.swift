import Foundation
import Testing
import WipeCore
@testable import DeviceAccess

struct AppListParsingTests {
    @Test func fullEntry() {
        let apps = parseApps([[
            "CFBundleIdentifier": "com.a", "CFBundleDisplayName": "Алфа", "CFBundleName": "A",
            "CFBundleShortVersionString": "2.1", "StaticDiskUsage": Int64(100), "DynamicDiskUsage": Int64(50),
            "UIFileSharingEnabled": true,
        ]])
        #expect(apps == [AppInfo(
            bundleID: "com.a", name: "Алфа", version: "2.1", staticBytes: 100, dynamicBytes: 50,
            fileSharingEnabled: true)])
    }

    @Test func nameFallsBackToBundleNameThenID() {
        let apps = parseApps([
            ["CFBundleIdentifier": "com.a", "CFBundleName": "A"],
            ["CFBundleIdentifier": "com.b"],
            ["CFBundleIdentifier": "com.c", "CFBundleDisplayName": "", "CFBundleName": "C"],
        ])
        #expect(apps.map(\.name) == ["A", "com.b", "C"])
    }

    @Test func missingValuesGetDefaults() {
        let a = parseApps([["CFBundleIdentifier": "com.a"]]).first
        #expect(a?.version == "")
        #expect(a?.staticBytes == 0)
        #expect(a?.dynamicBytes == 0)
        #expect(a?.fileSharingEnabled == false)
    }

    @Test func entriesWithoutBundleIDAreSkipped() {
        let apps = parseApps([["CFBundleName": "X"], ["CFBundleIdentifier": ""], ["CFBundleIdentifier": 5], ["CFBundleIdentifier": "ok"]])
        #expect(apps.map(\.bundleID) == ["ok"])
    }

    @Test func sizesAcceptIntegerTypes() {
        let apps = parseApps([
            ["CFBundleIdentifier": "a", "StaticDiskUsage": Int64(7), "DynamicDiskUsage": UInt64(8)],
            ["CFBundleIdentifier": "b", "StaticDiskUsage": Int(9), "DynamicDiskUsage": UInt(10)],
            ["CFBundleIdentifier": "c", "StaticDiskUsage": Double(11), "DynamicDiskUsage": NSNumber(value: 12)],
        ])
        #expect(apps.map(\.staticBytes) == [7, 9, 11])
        #expect(apps.map(\.dynamicBytes) == [8, 10, 12])
    }

    @Test func unexpectedTypesFallBackToDefaults() {
        let a = parseApps([[
            "CFBundleIdentifier": "com.a", "CFBundleDisplayName": 5, "CFBundleShortVersionString": 2,
            "StaticDiskUsage": "big", "DynamicDiskUsage": Int64(-5), "UIFileSharingEnabled": "yes",
        ]]).first
        #expect(a?.name == "com.a")
        #expect(a?.version == "")
        #expect(a?.staticBytes == 0)
        #expect(a?.dynamicBytes == 0)
        #expect(a?.fileSharingEnabled == false)
    }

    @Test func bundleIDValidation() {
        #expect(isValidBundleID("com.apple.Pages-2"))
        #expect(!isValidBundleID(""))
        #expect(!isValidBundleID("com.a b"))
        #expect(!isValidBundleID("com/a"))
        #expect(!isValidBundleID("com.а"))
        #expect(!isValidBundleID("a\n"))
    }
}
