import SwiftData
import SwiftUI

@main
struct SeddlyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var services = AppServices.shared
    @State private var lock = AppLock()
    @State private var showsStoreProblem = AppServices.shared.storeProblem != nil

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                if services.storeProblem != nil {
                    storeProblemBanner
                }
                ContentView()
            }
            .appServices(services)
            .environment(lock)
            .onOpenURL { services.links.open($0, in: services.context) }
            .modifier(AppAlerts(services: services, showsStoreProblem: $showsStoreProblem))
            .preferredColorScheme(LaunchArguments.isDark ? .dark : nil)
        }
        .modelContainer(services.container)
    }

    private var storeProblemBanner: some View {
        Button {
            showsStoreProblem = true
        } label: {
            Label("Temporary storage: changes will be lost", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, SeddlySpacing.xl)
                .frame(maxWidth: .infinity, minHeight: SeddlySize.target)
        }
        .foregroundStyle(SeddlyColors.overdue)
        .background(SeddlyColors.wash(.overdue))
    }
}

extension View {
    /// Makes the services available to `@Environment(SomeService.self)`.
    func appServices(_ services: AppServices) -> some View {
        environment(services)
            .environment(services.account)
            .environment(services.subscription)
            .environment(services.sync)
            .environment(services.calendar)
    }
}

/// Messages that don't belong to one screen.
private struct AppAlerts: ViewModifier {
    let services: AppServices
    @Binding var showsStoreProblem: Bool

    func body(content: Content) -> some View {
        content
            .tint(SeddlyColors.accentText)
            .alert("Your data couldn't be opened", isPresented: $showsStoreProblem) {
                Button("OK", role: .cancel) {}
            } message: {
                Text([services.storeProblem?.errorDescription, services.storeProblem?.recoverySuggestion]
                    .compactMap(\.self).joined(separator: "\n\n"))
            }
            .alert("Can't open this link", isPresented: isPresent(services.links.problem) { services.links.problem = nil }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(services.links.problem ?? "")
            }
            .alert("Not saved", isPresented: isPresent(services.store.saveErrorMessage) {
                services.store.saveErrorMessage = nil
            }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(services.store.saveErrorMessage ?? "")
            }
            .alert("Subscription changed", isPresented: isPresent(services.subscription.downgradeMessage) {
                services.subscription.dismissDowngradeMessage()
            }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(services.subscription.downgradeMessage ?? "")
            }
    }

    private func isPresent(_ message: String?, dismiss: @escaping @MainActor () -> Void) -> Binding<Bool> {
        Binding(read: { message != nil }, write: { if !$0 { dismiss() } })
    }
}
