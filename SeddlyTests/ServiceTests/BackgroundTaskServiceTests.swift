import Foundation
import Testing
@testable import Seddly

@Suite("Background refresh")
struct BackgroundTaskServiceTests {
    /// iOS stops the app at launch when it registers an identifier that the
    /// Info.plist does not list.
    @Test("The task identifier is declared in Info.plist")
    func identifierIsPermitted() {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        #expect(permitted?.contains(AppConstants.backgroundTaskIdentifier) == true)
    }
}
