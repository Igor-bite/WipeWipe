import Foundation
import WipeCore

/// До версии 0.1.0 у приложения был другой идентификатор: настройки один раз переезжают к новому.
enum LegacySettings {
    private static let oldDomain = "house.local.wipewipe"
    private static let doneKey = "legacySettingsMigrated"

    static func migrate(to defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)
        guard let old = UserDefaults(suiteName: oldDomain)?.persistentDomain(forName: oldDomain) else { return }
        for key in [AppSettings.archiveRootKey, AppSettings.largeVideoBytesKey] where defaults.object(forKey: key) == nil {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
    }
}
