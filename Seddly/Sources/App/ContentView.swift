import SwiftUI

struct ContentView: View {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage("selectedTab") private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppServices.self) private var services
    @Environment(AppLock.self) private var lock

    var body: some View {
        content
            // The cover is a separate window, which appears a moment after the
            // first frame.
            .opacity(lock.cover == .locked ? 0 : 1)
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: Task { await services.runForegroundPass() }
                case .background: services.cancelForegroundPass()
                default: break
                }
            }
            .onChange(of: services.links.isPending, initial: true) { _, isPending in
                // Links open in the ledger, whatever tab was used last.
                if isPending { selectedTab = 0 }
            }
    }

    @ViewBuilder
    private var content: some View {
        if hasCompletedOnboarding {
            TabView(selection: $selectedTab) {
                LedgerView()
                    .tabItem { Label("Ledger", systemImage: "list.bullet.clipboard") }
                    .tag(0)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gear") }
                    .tag(1)
            }
        } else {
            OnboardingView()
        }
    }
}

#Preview {
    ContentView().previewServices()
}
