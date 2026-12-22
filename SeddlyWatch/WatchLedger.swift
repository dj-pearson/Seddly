import Foundation
import Observation
import WatchConnectivity
import WidgetKit
import os

/// The watch's copy of the open commitments. The iPhone owns the data and sends
/// snapshots; the watch shows them and sends back what the user did.
@MainActor
@Observable
final class WatchLedger {
    enum Connection: Equatable {
        case waiting
        case requesting
        case upToDate
        /// Asked for an update, but the iPhone didn't answer.
        case unreachable
    }

    /// Nil until the iPhone has sent something for the first time.
    private(set) var snapshot: WatchSnapshot?
    private(set) var connection: Connection = .waiting

    @ObservationIgnored private let store: WatchSnapshotStore
    @ObservationIgnored private var receiver: Receiver?
    /// Fulfilled here, but still in snapshots the phone made before it knew.
    @ObservationIgnored private var fulfilled: Set<UUID> = []

    init(store: WatchSnapshotStore = WatchSnapshotStore()) {
        self.store = store
        snapshot = store.load()
        activate()
    }

    private func activate() {
        guard WCSession.isSupported() else { return }
        let receiver = Receiver(
            onReady: { [weak self] in Task { @MainActor in self?.requestSnapshot() } },
            onSnapshot: { [weak self] snapshot in Task { @MainActor in self?.receive(snapshot) } },
            onUnreachable: { [weak self] in Task { @MainActor in self?.connection = .unreachable } }
        )
        self.receiver = receiver
        WCSession.default.delegate = receiver
        WCSession.default.activate()
    }

    private func receive(_ new: WatchSnapshot) {
        fulfilled.formIntersection(new.items.map(\.id))
        show(fulfilled.reduce(new) { $0.removing($1) })
        connection = .upToDate
    }

    private func show(_ new: WatchSnapshot) {
        snapshot = new
        store.save(new)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Asks for current data. Works while the iPhone is nearby, even with the
    /// app closed there.
    func requestSnapshot() {
        guard let receiver, WCSession.default.activationState == .activated else { return }
        guard WCSession.default.isReachable else {
            connection = snapshot == nil ? .unreachable : .waiting
            return
        }
        connection = .requesting
        receiver.send(WatchCommand(action: .requestSnapshot, issuedAt: .now))
    }

    /// Removes the item here at once. The system keeps the command and delivers
    /// it when the iPhone is in reach, also after this app was closed.
    func fulfill(_ item: WatchSnapshot.Item) {
        guard let snapshot else { return }
        let command = WatchCommand(action: .fulfill, commitmentID: item.id, issuedAt: .now)
        guard let message = try? WatchMessage.dictionary(command) else { return }
        fulfilled.insert(item.id)
        show(snapshot.removing(item.id))
        WCSession.default.transferUserInfo(message)
    }

    /// WatchConnectivity calls its delegate on a background queue. This object
    /// has no mutable state and turns each message into a Sendable value first.
    private final class Receiver: NSObject, WCSessionDelegate, Sendable {
        private let onReady: @Sendable () -> Void
        private let onSnapshot: @Sendable (WatchSnapshot) -> Void
        private let onUnreachable: @Sendable () -> Void

        init(
            onReady: @escaping @Sendable () -> Void,
            onSnapshot: @escaping @Sendable (WatchSnapshot) -> Void,
            onUnreachable: @escaping @Sendable () -> Void
        ) {
            self.onReady = onReady
            self.onSnapshot = onSnapshot
            self.onUnreachable = onUnreachable
        }

        func send(_ command: WatchCommand) {
            guard let message = try? WatchMessage.dictionary(command) else { return }
            WCSession.default.sendMessage(message, replyHandler: nil) { @Sendable [onUnreachable] error in
                Logger(subsystem: "com.pearsonmedia.Seddly", category: "watch")
                    .error("iPhone didn't answer: \(error.localizedDescription, privacy: .public)")
                onUnreachable()
            }
        }

        func session(
            _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?
        ) {
            guard activationState == .activated else { return }
            receive(session.receivedApplicationContext)
            onReady()
        }

        func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
            receive(applicationContext)
        }

        private func receive(_ message: [String: Any]) {
            if let snapshot = WatchMessage.snapshot(in: message) { onSnapshot(snapshot) }
        }
    }
}
