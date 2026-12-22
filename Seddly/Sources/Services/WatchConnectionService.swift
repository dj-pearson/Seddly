import Foundation
import WatchConnectivity

/// The phone's side of the Apple Watch app: sends the open commitments and
/// carries out what the watch asks for. The watch has no database of its own.
@MainActor
final class WatchConnectionService {
    /// Handles a command; the app answers by sending a new snapshot.
    private let perform: @MainActor (WatchCommand) -> Void
    private let snapshot: @MainActor () -> WatchSnapshot
    private var receiver: Receiver?

    init(
        snapshot: @escaping @MainActor () -> WatchSnapshot,
        perform: @escaping @MainActor (WatchCommand) -> Void
    ) {
        self.snapshot = snapshot
        self.perform = perform
    }

    func activate() {
        guard WCSession.isSupported(), receiver == nil else { return }
        let receiver = Receiver(
            onReady: { [weak self] in Task { @MainActor in self?.send() } },
            onCommand: { [weak self] command in
                Task { @MainActor in
                    self?.perform(command)
                    self?.send()
                }
            }
        )
        self.receiver = receiver
        WCSession.default.delegate = receiver
        WCSession.default.activate()
    }

    /// The system keeps only the newest context and delivers it when the watch
    /// wakes up, so nothing has to be queued here.
    func send() {
        guard receiver != nil else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(WatchMessage.dictionary(snapshot()))
        } catch {
            AppLogger.sync.error("Watch update failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// WatchConnectivity calls its delegate on a background queue. This object
    /// has no mutable state and turns each message into a Sendable value first.
    private final class Receiver: NSObject, WCSessionDelegate, Sendable {
        private let onReady: @Sendable () -> Void
        private let onCommand: @Sendable (WatchCommand) -> Void

        init(onReady: @escaping @Sendable () -> Void, onCommand: @escaping @Sendable (WatchCommand) -> Void) {
            self.onReady = onReady
            self.onCommand = onCommand
        }

        func session(
            _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?
        ) {
            if activationState == .activated { onReady() }
        }

        func sessionDidBecomeInactive(_ session: WCSession) {}

        /// The user switched to another watch.
        func sessionDidDeactivate(_ session: WCSession) { session.activate() }

        func sessionWatchStateDidChange(_ session: WCSession) { onReady() }

        func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }

        func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { receive(userInfo) }

        private func receive(_ message: [String: Any]) {
            if let command = WatchMessage.command(in: message) { onCommand(command) }
        }
    }
}
