import UIKit
@preconcurrency import UserNotifications

/// Receives what SwiftUI has no API for: launch, pushes and notification taps.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // iOS stops the app if a background task is registered any later.
        BackgroundTaskService.register()
        BackgroundTaskService.scheduleNextRefresh()
        UNUserNotificationCenter.current().delegate = self
        AppServices.shared.launch()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await AppServices.shared.account.registerDevice(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        // Not shown to the user: sync also runs whenever the app is opened.
        AppLogger.sync.error("No push token: \(error.localizedDescription, privacy: .public)")
    }

    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        await AppServices.shared.handleSyncPush() ? .newData : .failed
    }
}

// The completion-handler versions, because the async ones may finish on a
// background thread, which UIKit doesn't allow here.
extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// Opens the commitment a reminder is about.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        Task { @MainActor in AppServices.shared.openReminder(identifier) }
        completionHandler()
    }
}
