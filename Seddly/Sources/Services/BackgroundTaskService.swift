import BackgroundTasks
import Foundation

/// Reads new screenshots while the app is closed. Text recognition and the
/// promise rules run on the device; nothing is sent until the app is opened.
enum BackgroundTaskService {
    /// Has to run before the app finishes launching, or iOS stops the app.
    static func register() {
        // `@Sendable`, so the closure isn't tied to the main actor: iOS calls
        // it on a queue of its own.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: AppConstants.backgroundTaskIdentifier, using: nil
        ) { @Sendable task in
            handle(task)
        }
    }

    static func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: AppConstants.backgroundTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Background App Refresh may be off. Opening the app catches up.
            AppLogger.processing.info("Refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func handle(_ task: BGTask) {
        scheduleNextRefresh()
        let work = Task { await AppServices.shared.runBackgroundPass() }
        task.expirationHandler = { @Sendable in work.cancel() }

        let completion = Completion(task: task)
        Task {
            await work.value
            completion.report(success: !work.isCancelled)
        }
    }

    /// `BGTask` is not Sendable, but it may be completed from any thread, and
    /// that is all this wrapper allows.
    private struct Completion: @unchecked Sendable {
        private let task: BGTask

        init(task: BGTask) { self.task = task }

        func report(success: Bool) { task.setTaskCompleted(success: success) }
    }
}
