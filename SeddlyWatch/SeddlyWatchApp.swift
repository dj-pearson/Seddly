import SwiftUI

@main
struct SeddlyWatchApp: App {
    @State private var ledger = WatchLedger()

    var body: some Scene {
        WindowGroup {
            WatchLedgerView()
                .environment(ledger)
        }
    }
}
