import AuthenticationServices
import SwiftUI

struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscription
    @Environment(\.openURL) private var openURL
    @AppStorage(AppGroupDefaults.Key.notificationsEnabled, store: AppGroupDefaults.store)
    private var notificationsEnabled = true
    @State private var digestTime = DigestNotificationService.time

    var body: some View {
        NavigationStack {
            List {
                Section("Plan") {
                    NavigationLink {
                        SubscriptionView()
                    } label: {
                        LabeledContent("Subscription", value: subscription.currentTier.displayName)
                    }
                    .accessibilityIdentifier("settings.subscription")
                    if subscription.currentTier >= .pro { PurchaseStatusRow() }
                }
                AccountSection()
                if subscription.currentTier >= .pro { AISection() }
                remindersSection
                AppLockSection()
                dataSection
                privacySection
                supportSection
                DeleteSection()
            }
            .navigationTitle("Settings")
        }
    }

    private var remindersSection: some View {
        Section("Reminders") {
            Toggle("Deadline reminders", isOn: $notificationsEnabled)
                .onChange(of: notificationsEnabled) { _, isOn in
                    Task {
                        if isOn {
                            await services.prepareReminders()
                        } else {
                            services.remindersSettingDidChange()
                        }
                    }
                }
            if notificationsEnabled {
                DatePicker(
                    "Daily summary",
                    selection: Binding(
                        read: { Calendar.current.date(from: digestTime) ?? .now },
                        write: {
                            digestTime = Calendar.current.dateComponents([.hour, .minute], from: $0)
                            DigestNotificationService.time = digestTime
                            services.remindersSettingDidChange()
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            }
            NavigationLink("Scheduled reminders") { ReminderListView() }
        }
    }

    private var dataSection: some View {
        Section("Your data") {
            NavigationLink("Export") { DataExportView() }
            NavigationLink("Merge duplicate names") { EntityMergeView() }
            NavigationLink("Workflows") { WorkflowManagementView() }
            NavigationLink("API access") { APIAccessView() }
        }
    }

    private var privacySection: some View {
        Section("Privacy") {
            NavigationLink("How your data is used") { PrivacyInfoView() }
            NavigationLink("What was sent") { PrivacyAuditView() }
            Button("Photo access") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .accessibilityHint("Opens the Settings app")
            Link("Privacy policy", destination: AppConfiguration.privacyPolicyURL)
        }
    }

    private var supportSection: some View {
        Section("Help") {
            Link("Get support", destination: AppConfiguration.supportURL)
            Link("Email support@seddly.com", destination: AppConfiguration.supportEmailURL)
            Link("Terms of service", destination: AppConfiguration.termsURL)
            LabeledContent("Version", value: Self.version)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

// MARK: - Plan

/// Shown only when the server doesn't know about the purchase yet.
private struct PurchaseStatusRow: View {
    @Environment(AccountService.self) private var account

    var body: some View {
        switch account.verification {
        case .idle, .verified:
            EmptyView()
        case .verifying:
            LabeledContent("Confirming your subscription") { ProgressView() }
        case .failed(let failure):
            FormMessage(text: failure.title, kind: .warning)
            Text("AI analysis and sync start once your subscription is confirmed. \(failure.nextStep)")
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
            Button("Try again") {
                Task { _ = try? await account.presentCurrentPurchase() }
            }
        }
    }
}

// MARK: - Account

/// For everyone who has an account, also after Pro+ ended, and for everyone
/// who may create one to sync.
private struct AccountSection: View {
    @Environment(AppServices.self) private var services
    @Environment(AccountService.self) private var account
    @Environment(SyncCoordinator.self) private var sync
    @Environment(SubscriptionService.self) private var subscription
    @State private var isSigningIn = false
    @State private var problem: String?

    private var canSync: Bool { subscription.isSyncEnabled }

    var body: some View {
        if canSync || account.identity != nil {
            Section {
                if account.isSignedInForSync {
                    LabeledContent("Signed in", value: account.identity?.email ?? String(localized: "with Apple"))
                    if canSync { syncStatus }
                } else if account.identity != nil {
                    LabeledContent("Account", value: String(localized: "Anonymous"))
                }
                if canSync, !account.isSignedInForSync { signIn }
                if account.identity != nil {
                    Button("Sign out") { Task { await account.signOut() } }
                        .accessibilityIdentifier("settings.signOut")
                }
            } header: {
                Text("Account")
            } footer: {
                footer
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if canSync, !account.isSignedInForSync {
            Text("Sign in to keep your ledger the same on all your devices. If you signed in with another account before, items synced with that account are removed from this device.")
        } else if !account.isSignedInForSync {
            Text("A random ID that confirms your subscription to Seddly's server. It isn't linked to your name or email.")
        }
    }

    @ViewBuilder
    private var signIn: some View {
        SignInWithAppleButton(.signIn) { request in
            account.prepareAppleRequest(request)
        } onCompletion: { result in
            isSigningIn = true
            Task {
                problem = await account.finishAppleSignIn(result)
                isSigningIn = false
                await services.syncNow()
            }
        }
        .frame(height: SeddlySize.target)
        .disabled(isSigningIn)
        if isSigningIn { ProgressView("Signing in…") }
        if let problem { FormMessage(text: problem) }
    }

    @ViewBuilder
    private var syncStatus: some View {
        switch sync.state {
        case .idle:
            Text("Not synced yet")
        case .syncing:
            LabeledContent("Syncing…") { ProgressView() }
        case .synced(let date):
            LabeledContent("Last synced", value: date, format: .dateTime.month().day().hour().minute())
        case .failed(let failure):
            FormMessage(text: "\(failure.title). \(failure.nextStep)")
        }
        if sync.pendingCount > 0 { LabeledContent("Waiting to upload", value: sync.pendingCount, format: .number) }
        if sync.rejectedCount > 0 {
            FormMessage(
                text: String(localized: "\(sync.rejectedCount) items couldn't be uploaded. They stay on this device. Edit them, or sync again."),
                kind: .warning
            )
        }
        Button("Sync now") { Task { await services.syncNow(isManual: true) } }
            .disabled(sync.state == .syncing)
    }
}

// MARK: - AI

private struct AISection: View {
    @AppStorage(AppGroupDefaults.Key.offlineMode, store: AppGroupDefaults.store) private var isOnDeviceOnly = false
    @AppStorage(AppGroupDefaults.Key.autoAnalyze, store: AppGroupDefaults.store) private var sendsWithoutAsking = false
    @State private var isAskingForConsent = false

    var body: some View {
        Section {
            Toggle("Use on-device detection only", isOn: $isOnDeviceOnly)
            if !isOnDeviceOnly {
                Toggle("Send without asking", isOn: Binding(
                    read: { sendsWithoutAsking },
                    write: { if $0 { isAskingForConsent = true } else { sendsWithoutAsking = false } }
                ))
                .accessibilityIdentifier("settings.sendWithoutAsking")
            }
        } header: {
            Text("AI analysis")
        } footer: {
            if isOnDeviceOnly {
                Text("No text is sent for AI analysis. On-device detection may miss promises.")
            } else if sendsWithoutAsking {
                Text("Text from new screenshots goes to Seddly's server, hosted by Supabase, and to Anthropic without showing it to you first.")
            } else {
                Text("You see the text of each screenshot and decide before it is sent.")
            }
        }
        .sheet(isPresented: $isAskingForConsent) {
            ConsentView { sendsWithoutAsking = true }
        }
    }

    private struct ConsentView: View {
        let onAgree: () -> Void
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        Text("Seddly will send the text of every new screenshot that may contain a promise, without showing it to you first.")
                    }
                    Section { AIDisclosure() }
                    Section {
                        Button("Send without asking") {
                            onAgree()
                            dismiss()
                        }
                        .buttonStyle(.seddlyPrimary)
                        .accessibilityIdentifier("consent.agree")
                        Button("Keep asking me") { dismiss() }
                            .buttonStyle(.seddlySecondary)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                .navigationTitle("Send without asking?")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

// MARK: - App Lock

private struct AppLockSection: View {
    @Environment(AppLock.self) private var lock
    @Environment(AppServices.self) private var services
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("App Lock", isOn: Binding(
                read: { lock.isEnabled },
                write: { isOn in
                    Task {
                        problem = await lock.setEnabled(isOn)
                        services.appLockSettingDidChange()
                    }
                }
            ))
            .disabled(lock.isAuthenticating)
            .accessibilityIdentifier("settings.appLock")
            if let problem { FormMessage(text: problem) }
        } header: {
            Text("Security")
        } footer: {
            Text("Asks for Face ID, Touch ID or your passcode when Seddly opens and after 30 seconds away, and hides it in the app switcher. Widgets and notifications then show no names or promises.")
        }
    }
}

// MARK: - Deleting

private struct DeleteSection: View {
    @Environment(AppServices.self) private var services
    @Environment(AccountService.self) private var account
    @State private var isConfirming = false
    @State private var isDeleting = false
    @State private var outcome: Outcome?

    private struct Outcome {
        let title: LocalizedStringKey
        let text: String
    }

    private var hasAccount: Bool { account.identity != nil }

    var body: some View {
        Section {
            Button(role: .destructive) {
                isConfirming = true
            } label: {
                // A plain HStack: inside LabeledContent the row became static
                // text, and lost its button trait and identifier.
                HStack {
                    Text(hasAccount ? "Delete account and all data" : "Delete all data")
                        .foregroundStyle(SeddlyColors.overdue)
                    Spacer()
                    if isDeleting { ProgressView() }
                }
            }
            .disabled(isDeleting)
            .accessibilityIdentifier("settings.delete")
        }
        .alert(hasAccount ? "Delete your account and all data?" : "Delete all data?", isPresented: $isConfirming) {
            Button("Delete everything", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            if hasAccount {
                Text("This deletes everything on this device, your account and all synced data on our servers. It doesn't cancel your subscription; do that in the App Store. It can't be undone.")
            } else {
                Text("This deletes everything Seddly saved on this device. It can't be undone.")
            }
        }
        .alert(outcome?.title ?? "", isPresented: Binding(read: { outcome != nil }, write: { if !$0 { outcome = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(outcome?.text ?? "")
        }
    }

    private func delete() {
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                let note = try await services.deleteEverything()
                outcome = Outcome(
                    title: "Everything is deleted", text: note ?? String(localized: "Seddly is empty now, as after a new install.")
                )
            } catch is CancellationError {
                // The user closed the Apple dialog. Nothing was deleted.
            } catch {
                outcome = Outcome(
                    title: "Not deleted", text: String(localized: "\(error.localizedDescription) Your data is still there.")
                )
            }
        }
    }
}

#Preview {
    SettingsView().previewServices()
}
