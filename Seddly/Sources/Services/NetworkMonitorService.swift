import Foundation
import Network
import Observation

@MainActor
@Observable
final class NetworkMonitorService {
    static let shared = NetworkMonitorService()

    private(set) var isConnected = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        // `@Sendable`, because Network calls this on its own queue.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let isConnected = path.status == .satisfied
            Task { @MainActor in self?.isConnected = isConnected }
        }
        monitor.start(queue: DispatchQueue(label: "com.pearsonmedia.Seddly.networkMonitor"))
    }
}
