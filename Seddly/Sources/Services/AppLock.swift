import LocalAuthentication
import Observation
import SwiftUI

/// Hides the app until Face ID, Touch ID or the device passcode confirms that
/// it is the owner.
///
/// The cover has a window of its own, because sheets and alerts lie above
/// everything in the main window.
@MainActor
@Observable
final class AppLock {
    enum Cover: Equatable {
        case none
        /// While the app is not in front, so the app switcher shows nothing.
        case privacy
        case locked
    }

    /// How long the app may be away before it locks.
    nonisolated static let timeout: TimeInterval = 30

    private(set) var isEnabled: Bool
    private(set) var cover: Cover
    private(set) var isAuthenticating = false
    /// Why the last attempt failed, with what to do.
    private(set) var problem: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var leftAt: Date?
    /// The system prompt itself makes the app inactive and then active again.
    /// Asking once per lock keeps a cancelled prompt from coming straight back.
    @ObservationIgnored private var shouldPrompt = false
    @ObservationIgnored private var window: UIWindow?

    init(defaults: UserDefaults = AppGroupDefaults.store) {
        self.defaults = defaults
        let isEnabled = defaults.bool(forKey: AppGroupDefaults.Key.appLock)
        self.isEnabled = isEnabled
        // A first frame must not show anything either.
        cover = isEnabled ? .locked : .none
        for event in SceneEvent.allCases { observe(event) }
    }

    /// True after a launch, after `timeout`, and when the clock was set back.
    nonisolated static func locks(leftAt: Date?, now: Date) -> Bool {
        guard let leftAt else { return true }
        return !(0 ..< timeout).contains(now.timeIntervalSince(leftAt))
    }

    // MARK: - Setting

    /// Changes the setting once the owner is confirmed. Returns why it didn't.
    func setEnabled(_ isOn: Bool) async -> String? {
        do {
            let reason = isOn
                ? String(localized: "Confirm it's you to turn on App Lock.")
                : String(localized: "Confirm it's you to turn off App Lock.")
            guard try await authenticate(reason: reason) else { return nil }
        } catch {
            return Self.explanation(for: error)
        }
        isEnabled = isOn
        defaults.set(isOn, forKey: AppGroupDefaults.Key.appLock)
        return nil
    }

    // MARK: - Unlocking

    func unlock() async {
        guard cover == .locked else { return }
        do {
            guard try await authenticate(reason: String(localized: "Unlock Seddly to see your commitments.")) else { return }
            problem = nil
            leftAt = .now
            setCover(.none)
        } catch {
            problem = Self.explanation(for: error)
        }
    }

    /// False if the user cancelled. The policy includes the passcode, so
    /// nobody is locked out by a face or finger that isn't recognised.
    private func authenticate(reason: String) async throws -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            return false
        }
    }

    private static func explanation(for error: any Error) -> String {
        AppLogger.biometrics.error("Authentication failed: \(error.localizedDescription, privacy: .public)")
        if (error as? LAError)?.code == .passcodeNotSet {
            return String(localized: "App Lock needs a device passcode. Set one in the Settings app, then try again.")
        }
        return String(localized: "Seddly couldn't confirm it's you: \(error.localizedDescription) Try again.")
    }

    // MARK: - App leaving and returning

    private enum SceneEvent: CaseIterable, Sendable {
        case willEnterForeground, didActivate, willDeactivate, didEnterBackground

        @MainActor var name: Notification.Name {
            switch self {
            case .willEnterForeground: UIScene.willEnterForegroundNotification
            case .didActivate: UIScene.didActivateNotification
            case .willDeactivate: UIScene.willDeactivateNotification
            case .didEnterBackground: UIScene.didEnterBackgroundNotification
            }
        }
    }

    private func observe(_ event: SceneEvent) {
        // No queue: the cover has to be up before the system takes its picture
        // for the app switcher. UIKit posts these on the main thread.
        _ = NotificationCenter.default.addObserver(forName: event.name, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    private func handle(_ event: SceneEvent) {
        switch event {
        case .willEnterForeground: willEnterForeground()
        case .didActivate: didActivate()
        case .willDeactivate: willDeactivate()
        case .didEnterBackground: leftAt = .now
        }
    }

    private func willEnterForeground() {
        guard isEnabled, Self.locks(leftAt: leftAt, now: .now) else { return }
        shouldPrompt = true
        setCover(.locked)
    }

    private func didActivate() {
        if cover == .privacy { setCover(.none) }
        guard cover == .locked, shouldPrompt else { return }
        shouldPrompt = false
        Task { await unlock() }
    }

    private func willDeactivate() {
        if isEnabled, cover == .none { setCover(.privacy) }
    }

    private func setCover(_ newCover: Cover) {
        cover = newCover
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for other in scene.windows where other !== window {
            // The keyboard would stay above the cover.
            if newCover == .locked { other.endEditing(true) }
            other.accessibilityElementsHidden = newCover != .none
        }
        if newCover == .none {
            window?.isHidden = true
            window = nil
        } else if window == nil {
            window = makeWindow(in: scene)
        }
    }

    private func makeWindow(in scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = UIHostingController(rootView: AppLockCoverView(lock: self))
        window.isHidden = false
        return window
    }
}

private struct AppLockCoverView: View {
    let lock: AppLock

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            if lock.cover == .locked {
                lockedContent
            } else {
                Text(verbatim: "Seddly")
                    .font(.title2.bold())
            }
        }
    }

    private var lockedContent: some View {
        ScrollView {
            VStack(spacing: SeddlySpacing.xl) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(SeddlyColors.accentText)
                    .accessibilityHidden(true)
                Text("Seddly is locked")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if let problem = lock.problem { FormMessage(text: problem) }
                Button("Unlock") {
                    Task { await lock.unlock() }
                }
                .buttonStyle(.seddlyPrimary)
                .disabled(lock.isAuthenticating)
                .accessibilityIdentifier("lock.unlock")
            }
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .padding(SeddlySpacing.xxl)
        }
        .defaultScrollAnchor(.center)
    }
}
