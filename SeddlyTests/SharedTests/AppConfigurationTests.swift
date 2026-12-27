import Foundation
import Testing
@testable import Seddly

@Suite("App configuration")
struct AppConfigurationTests {
    @Test("Values nobody filled in count as missing", arguments: [
        "", "https://your-project-ref.supabase.co", "YOUR_SUPABASE_ANON_KEY", "REPLACE_WITH_KEY", "$(SUPABASE_KEY)",
    ])
    func placeholders(_ value: String) {
        #expect(AppConfiguration.isPlaceholder(value))
    }

    @Test("Real values are accepted", arguments: ["https://abcdefgh.supabase.co", "sb_publishable_abc123"])
    func realValues(_ value: String) {
        #expect(!AppConfiguration.isPlaceholder(value))
    }

    @Test("A Release build without a backend doesn't sell paid plans")
    func paidPlans() {
        let backend = BackendConfiguration(url: URL(string: "https://abcdefgh.supabase.co")!, anonKey: "key")
        #expect(!AppConfiguration.sellsPaidPlans(isRelease: true, backend: nil))
        #expect(AppConfiguration.sellsPaidPlans(isRelease: true, backend: backend))
        #expect(AppConfiguration.sellsPaidPlans(isRelease: false, backend: nil))
    }

    @Test("Legal pages are on the website over HTTPS")
    func legalPages() {
        #expect(AppConfiguration.termsURL.absoluteString == "https://seddly.com/terms")
        #expect(AppConfiguration.privacyURL.absoluteString == "https://seddly.com/privacy")
    }
}
