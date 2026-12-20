import Foundation

public struct StorageBreakdown: Equatable, Sendable {
    public let total, free, photos, apps, other, pendingRecentlyDeleted: Int64

    public init(total: Int64, free: Int64, photos: Int64, apps: Int64, other: Int64, pendingRecentlyDeleted: Int64) {
        self.total = total
        self.free = free
        self.photos = photos
        self.apps = apps
        self.other = other
        self.pendingRecentlyDeleted = pendingRecentlyDeleted
    }
}

/// `other = max(0, total − free − photos − apps)`; `pending` передаётся как есть (уже входит в «занято»).
public func makeBreakdown(storage: StorageInfo, photoBytes: Int64, appBytes: Int64, pending: Int64) -> StorageBreakdown {
    let other = max(0, storage.totalBytes - storage.availableBytes - photoBytes - appBytes)
    return StorageBreakdown(
        total: storage.totalBytes, free: storage.availableBytes, photos: photoBytes, apps: appBytes,
        other: other, pendingRecentlyDeleted: pending)
}
