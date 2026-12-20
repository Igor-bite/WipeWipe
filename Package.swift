// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WipeWipe",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "WipeWipeApp", targets: ["WipeWipeApp"]),
        .executable(name: "wipe-probe", targets: ["wipe-probe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .systemLibrary(
            name: "CLibIMobileDevice",
            pkgConfig: "libimobiledevice-1.0",
            providers: [.brew(["libimobiledevice"])]
        ),
        .target(
            name: "WipeCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(
            name: "DeviceAccess",
            dependencies: ["WipeCore", "CLibIMobileDevice"]
        ),
        .executableTarget(name: "wipe-probe", dependencies: ["DeviceAccess"]),
        .executableTarget(name: "WipeWipeApp", dependencies: ["WipeCore", "DeviceAccess"]),
        .testTarget(name: "WipeCoreTests", dependencies: ["WipeCore"]),
        .testTarget(name: "DeviceAccessTests", dependencies: ["DeviceAccess", "CLibIMobileDevice"]),
    ],
    swiftLanguageModes: [.v6]
)
