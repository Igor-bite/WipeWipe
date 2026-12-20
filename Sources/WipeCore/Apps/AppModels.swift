public struct AppInfo: Sendable, Identifiable, Hashable {
    public let bundleID: String
    public var id: String { bundleID }
    public let name: String
    public let version: String
    public let staticBytes: Int64
    public let dynamicBytes: Int64
    public let fileSharingEnabled: Bool
    public var totalBytes: Int64 { staticBytes + dynamicBytes }

    public init(
        bundleID: String, name: String, version: String, staticBytes: Int64, dynamicBytes: Int64,
        fileSharingEnabled: Bool
    ) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.staticBytes = staticBytes
        self.dynamicBytes = dynamicBytes
        self.fileSharingEnabled = fileSharingEnabled
    }
}

public enum AppLabel: String, Sendable { case heavy, bloated, hasFiles }

public enum AppLabels {
    static let heavyTopCount = 10
    static let heavyBytes: Int64 = 1_000_000_000
    static let bloatedMinDynamicBytes: Int64 = 500_000_000
    static let bloatedRatio: Int64 = 3

    /// heavy: в топ-10 по totalBytes (непустое) ИЛИ totalBytes ≥ 1 ГБ;
    /// bloated: dynamic ≥ 3×static И dynamic ≥ 500 МБ; hasFiles: fileSharingEnabled.
    public static func labels(for app: AppInfo, among all: [AppInfo]) -> Set<AppLabel> {
        var result: Set<AppLabel> = []
        if app.totalBytes >= heavyBytes {
            result.insert(.heavy)
        } else if app.totalBytes > 0 {
            let larger = all.lazy.filter { $0.totalBytes > app.totalBytes }.count
            if larger < heavyTopCount { result.insert(.heavy) }
        }
        if app.dynamicBytes >= bloatedMinDynamicBytes, app.dynamicBytes >= bloatedRatio * app.staticBytes {
            result.insert(.bloated)
        }
        if app.fileSharingEnabled { result.insert(.hasFiles) }
        return result
    }
}
