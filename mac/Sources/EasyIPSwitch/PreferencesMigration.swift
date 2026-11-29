import Foundation

/// Migrates UserDefaults preferences from Easy IP-Switch (v1.x) to AV IP-Switch
/// so existing users keep their language, theme, and terms acceptance.
enum PreferencesMigration {
    static let legacySuiteName = "com.angelivisions.easyipswitch"

    static let keyPairs: [(legacy: String, current: String)] = [
        ("EasyIPSwitch.termsAccepted", "AVIPSwitch.termsAccepted"),
        ("EasyIPSwitch.isDark", "AVIPSwitch.isDark"),
        ("EasyIPSwitch.language", "AVIPSwitch.language")
    ]

    static func migrateStandardIfNeeded() {
        let suite = legacyUserDefaultsIfNeeded(for: .standard)
        for pair in keyPairs {
            migrateKey(
                legacyKey: pair.legacy,
                newKey: pair.current,
                in: .standard,
                legacySuite: suite
            )
        }
    }

    static func migrateKey(
        legacyKey: String,
        newKey: String,
        in target: UserDefaults,
        legacySuite: UserDefaults? = nil
    ) {
        guard target.object(forKey: newKey) == nil else { return }

        if let value = target.object(forKey: legacyKey) {
            target.set(value, forKey: newKey)
            return
        }

        if let suiteValue = legacySuite?.object(forKey: legacyKey) {
            target.set(suiteValue, forKey: newKey)
        }
    }

    static func legacyUserDefaultsIfNeeded(for target: UserDefaults) -> UserDefaults? {
        guard target === UserDefaults.standard else { return nil }
        guard Bundle.main.bundleIdentifier != legacySuiteName else { return nil }
        return UserDefaults(suiteName: legacySuiteName)
    }
}
