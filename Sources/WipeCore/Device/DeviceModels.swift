public struct DeviceInfo: Sendable, Equatable {
    public let udid: String
    public let name: String
    public let productType: String
    public let iosVersion: String

    public init(udid: String, name: String, productType: String, iosVersion: String) {
        self.udid = udid
        self.name = name
        self.productType = productType
        self.iosVersion = iosVersion
    }
}

public struct StorageInfo: Sendable, Equatable {
    public let totalBytes: Int64
    public let availableBytes: Int64

    public init(totalBytes: Int64, availableBytes: Int64) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }
}

public enum DeviceError: Error, Equatable, Sendable {
    case notFound, notTrusted, pairingPending, locked, disconnected
    case service(String)
}
