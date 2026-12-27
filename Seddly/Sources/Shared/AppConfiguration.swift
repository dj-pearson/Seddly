import Foundation

/// Build-time settings from Info.plist, which Seddly/Config/*.xcconfig fills in.
enum AppConfiguration {
    /// Nil when the build has no Supabase project. The free tier works without
    /// one; online features then report `ServiceFailure.notConfigured`.
    static let backend: BackendConfiguration? = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let url = httpsURL(info["SUPABASE_URL"]),
              let key = info["SUPABASE_KEY"] as? String, !isPlaceholder(key) else { return nil }
        // The extraction endpoint may be overridden; its siblings live next to it.
        let functions = httpsURL(info["AI_EXTRACTION_ENDPOINT"])?.deletingLastPathComponent()
        return BackendConfiguration(url: url, anonKey: key, functionsURL: functions)
    }()

    static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    /// Pro and Pro+ are sold only when the AI and sync they pay for can work.
    /// Debug builds keep selling, for StoreKit testing without a backend.
    static func sellsPaidPlans(isRelease: Bool = isReleaseBuild, backend: BackendConfiguration? = backend) -> Bool {
        !isRelease || backend != nil
    }

    /// Says loudly, once at launch, that this build can't deliver paid plans.
    static func reportMissingBackend() {
        guard !sellsPaidPlans() else { return }
        AppLogger.general.fault(
            "Release build without SUPABASE_URL/SUPABASE_KEY: Pro and Pro+ are hidden. Fill in Seddly/Config/Release.xcconfig."
        )
    }

    static let termsURL = website("/terms")
    /// Apple's standard licence, which applies to subscriptions bought in the app.
    static let appleEULAURL: URL = {
        guard let url = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/") else {
            preconditionFailure("Not a valid address")
        }
        return url
    }()
    /// What leaves the device, in plain words.
    static let privacyURL = website("/privacy")
    static let privacyPolicyURL = website("/privacy/legal")
    static let supportURL = website("/support")
    static let supportEmailURL: URL = {
        guard let url = URL(string: "mailto:support@seddly.com") else { preconditionFailure("Not a valid address") }
        return url
    }()

    private static func website(_ path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "seddly.com"
        parts.path = path
        guard let url = parts.url else { preconditionFailure("Not a valid path: \(path)") }
        return url
    }

    private static func httpsURL(_ value: Any?) -> URL? {
        guard let text = value as? String, !isPlaceholder(text),
              let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    static func isPlaceholder(_ value: String) -> Bool {
        value.isEmpty || value.hasPrefix("$(") || value.lowercased().contains("your-")
            || value.contains("YOUR_") || value.contains("REPLACE_") || value.contains("placeholder.supabase.co")
    }
}
