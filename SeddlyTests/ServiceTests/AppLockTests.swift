import Foundation
import Testing
@testable import Seddly

@Suite("App Lock")
struct AppLockTests {
    @Test("Locks after a launch, after the timeout, and when the clock was set back")
    func timing() {
        let now = Date.now
        #expect(AppLock.locks(leftAt: nil, now: now))
        #expect(!AppLock.locks(leftAt: now.addingTimeInterval(-5), now: now))
        #expect(AppLock.locks(leftAt: now.addingTimeInterval(-AppLock.timeout), now: now))
        #expect(AppLock.locks(leftAt: now.addingTimeInterval(60), now: now))
    }

    @MainActor
    @Test("The app starts covered when the setting is on")
    func start() throws {
        let name = "AppLockTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(AppLock(defaults: defaults).cover == .none)
        defaults.set(true, forKey: AppGroupDefaults.Key.appLock)
        #expect(AppLock(defaults: defaults).cover == .locked)
    }
}
