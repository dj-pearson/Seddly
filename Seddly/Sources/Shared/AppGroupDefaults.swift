import Foundation

/// Settings shared by the app and its extensions.
///
/// `UserDefaults(suiteName:)` returns nil only for a malformed suite name; the
/// fallback keeps the app usable if the App Group entitlement is missing.
enum AppGroupDefaults {
    static var store: UserDefaults { UserDefaults(suiteName: AppConstants.appGroupIdentifier) ?? .standard }

    enum Key {
        static let notificationsEnabled = "notificationsEnabled"
        static let scanCursor = "scanCursor"
        static let syncActive = "syncActive"
        static let currentTier = "currentTier"
        static let autoAnalyze = "autoAnalyze"
        static let offlineMode = "offlineMode"
        static let mutedReminders = "mutedReminders"
        static let appLock = "appLock"
        static let liveActivity = "liveActivity"
        /// Seconds since the reference date, for `@AppStorage`.
        static let lastViewed = "ledgerLastViewed"
    }

    /// Send text to the AI without showing it first. Off until the user turns
    /// it on.
    static var isAutoAnalyzeOn: Bool { store.bool(forKey: Key.autoAnalyze) }

    /// The user's choice to never send anything to the AI.
    static var isOfflineModeOn: Bool { store.bool(forKey: Key.offlineMode) }

    /// App Lock is on, so nothing outside the app may show names or promises.
    static var isAppLockOn: Bool { store.bool(forKey: Key.appLock) }

    /// Reminders are on until the user turns them off. An unset key must not
    /// read as "off", which is what `bool(forKey:)` would return.
    static var notificationsEnabled: Bool {
        store.object(forKey: Key.notificationsEnabled) as? Bool ?? true
    }

    /// True while this device is signed in to Pro+ sync, so extensions know a
    /// delete has to be remembered for the server.
    static var isSyncActive: Bool {
        get { store.bool(forKey: Key.syncActive) }
        set { store.set(newValue, forKey: Key.syncActive) }
    }

    /// Tier resolved at the last launch. Read by extensions, which do not run
    /// StoreKit, and by the app to notice a lapse that happened while closed.
    static var lastKnownTier: SubscriptionTier? {
        get { store.string(forKey: Key.currentTier).flatMap(SubscriptionTier.init(rawValue:)) }
        set { store.set(newValue?.rawValue, forKey: Key.currentTier) }
    }

    /// Identifiers of reminders the user cancelled one by one.
    static var mutedReminders: Set<String> {
        get { Set(store.stringArray(forKey: Key.mutedReminders) ?? []) }
        set { store.set(newValue.sorted(), forKey: Key.mutedReminders) }
    }

    static var liveActivity: LiveActivityRecord {
        get {
            store.data(forKey: Key.liveActivity)
                .flatMap { try? JSONDecoder().decode(LiveActivityRecord.self, from: $0) } ?? LiveActivityRecord()
        }
        set { store.set(try? JSONEncoder().encode(newValue), forKey: Key.liveActivity) }
    }

    static var scanCursor: Date? {
        get { store.object(forKey: Key.scanCursor) as? Date }
        set { store.set(newValue, forKey: Key.scanCursor) }
    }
}
