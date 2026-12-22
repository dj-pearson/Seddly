import AuthenticationServices
import SwiftUI

struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(AccountService.self) private var account
    @Environment(SyncCoordinator.self) private var sync
    @Environment(SubscriptionService.self) private var subscriptionService
    @Environment(BiometricService.self) private var biometricService
    @AppStorage(AppGroupDefaults.Key.offlineMode, store: AppGroupDefaults.store) private var offlineMode = false
    @AppStorage(AppGroupDefaults.Key.autoAnalyze, store: AppGroupDefaults.store) private var autoAnalyze = false
    @AppStorage(AppGroupDefaults.Key.notificationsEnabled, store: AppGroupDefaults.store)
    private var notificationsEnabled = true
    @State private var digestTime = DigestNotificationService.time
    @State private var showDeleteConfirmation = false
    @State private var isDeleting = false
    @State private var isSigningIn = false
    @State private var signInError: String?
    @State private var notice: Notice?

    private struct Notice {
        var title: String
        var text: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Photo Access") {
                    NavigationLink("What Seddly Can See") {
                        PrivacyInfoView()
                    }
                    Button("Manage in Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

                // App Lock
                Section {
                    appLockToggle
                } header: {
                    Text("Privacy")
                } footer: {
                    appLockFooter
                }

                if subscriptionService.currentTier >= .pro {
                    Section("AI Processing") {
                        Toggle("Offline Mode", isOn: $offlineMode)
                        Text("All processing stays on your device. Commitment detection may be less accurate.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if !offlineMode {
                            Toggle("Send without asking", isOn: $autoAnalyze)
                            Text(autoAnalyze
                                ? "Text from new screenshots is sent for AI analysis without showing it to you first."
                                : "You see the text of each screenshot and decide before it is sent for AI analysis.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Notifications") {
                    Toggle("Deadline Alerts", isOn: $notificationsEnabled)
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
                            "Daily Digest Time",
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
                    NavigationLink("Scheduled Reminders") {
                        ReminderListView()
                    }
                }

                Section("Subscription") {
                    NavigationLink("Manage Subscription") {
                        SubscriptionView()
                    }
                    if subscriptionService.currentTier >= .pro { purchaseStatus }
                }

                if subscriptionService.isSyncEnabled || account.identity != nil { accountSection }

                Section("Data") {
                    NavigationLink("Export Data") {
                        DataExportView()
                    }
                    NavigationLink("Merge Duplicate Entities") {
                        EntityMergeView()
                    }
                    NavigationLink("Custom Workflows") {
                        WorkflowManagementView()
                    }
                    NavigationLink("API Access") {
                        APIAccessView()
                    }
                }

                Section("Privacy") {
                    NavigationLink("How Your Data Works") {
                        PrivacyInfoView()
                    }
                    NavigationLink("Privacy Audit Report") {
                        PrivacyAuditView()
                    }
                    Button("Delete All Data", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
                }
            }
            .navigationTitle("Settings")
            .alert("Delete All Data?", isPresented: $showDeleteConfirmation) {
                Button("Delete Everything", role: .destructive) { deleteEverything() }
                Button("Cancel", role: .cancel) {}
            } message: {
                if account.identity == nil {
                    Text("This permanently deletes everything Seddly saved on this device. This cannot be undone.")
                } else {
                    Text("This permanently deletes everything on this device and your account with all synced data on "
                        + "our servers. It does not cancel your subscription; do that in the App Store. "
                        + "This cannot be undone.")
                }
            }
            .alert(notice?.title ?? "", isPresented: Binding(read: { notice != nil }, write: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(notice?.text ?? "")
            }
            .overlay {
                if isDeleting {
                    ProgressView("Deleting…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
                }
            }
            .disabled(isDeleting)
        }
    }

    // MARK: - App Lock

    @ViewBuilder
    private var appLockToggle: some View {
        let availability = biometricService.availability()
        switch availability {
        case .available(let kind):
            @Bindable var vm = biometricService
            Toggle("Require \(kind.displayName) to open Seddly", isOn: $vm.isAppLockEnabled)
        case .notEnrolled:
            HStack {
                Text("App Lock")
                Spacer()
                Text("Enroll Face ID or Touch ID in Settings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .unavailable:
            HStack {
                Text("App Lock")
                Spacer()
                Text("Unavailable on this device")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var appLockFooter: some View {
        if biometricService.isAppLockEnabled {
            Text("Seddly will require authentication on launch and whenever it has been in the background for more than 30 seconds.")
        } else {
            Text("Lock the app so commitments, entity profiles, and data exports can only be viewed after you authenticate.")
        }
    }

    // MARK: - Account and sync

    /// Shown only when the server doesn't know about the purchase yet.
    @ViewBuilder
    private var purchaseStatus: some View {
        switch account.verification {
        case .idle, .verified:
            EmptyView()
        case .verifying:
            LabeledContent("Confirming your subscription") { ProgressView() }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 4) {
                Label(failure.title, systemImage: "exclamationmark.triangle")
                Text("AI analysis and sync start once your subscription is confirmed. \(failure.nextStep)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { _ = try? await account.presentCurrentPurchase() }
                }
            }
        }
    }

    private var accountSection: some View {
        Section {
            if account.isSignedInForSync {
                LabeledContent("Signed in", value: account.identity?.email ?? "with Apple")
                if subscriptionService.isSyncEnabled { syncStatus }
                Button("Sign Out") { Task { await account.signOut() } }
            } else if subscriptionService.isSyncEnabled {
                SignInWithAppleButton(.signIn) { request in
                    account.prepareAppleRequest(request)
                } onCompletion: { result in
                    isSigningIn = true
                    Task {
                        signInError = await account.finishAppleSignIn(result)
                        isSigningIn = false
                        await services.syncNow()
                    }
                }
                .frame(height: 44)
                .disabled(isSigningIn)
                if isSigningIn { ProgressView() }
                if let signInError {
                    Text(signInError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } else {
                LabeledContent("Account", value: "Anonymous")
            }
        } header: {
            Text("Account and Sync")
        } footer: {
            if !account.isSignedInForSync, subscriptionService.isSyncEnabled {
                Text("Sign in to keep your ledger the same on all your devices.")
            }
        }
    }

    @ViewBuilder
    private var syncStatus: some View {
        HStack {
            switch sync.state {
            case .idle:
                Text("Not synced yet")
            case .syncing:
                Text("Syncing…")
                Spacer()
                ProgressView()
            case .synced(let date):
                Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))")
            case .failed(let failure):
                VStack(alignment: .leading) {
                    Label(failure.title, systemImage: "exclamationmark.triangle")
                    Text(failure.nextStep)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        if sync.pendingCount > 0 {
            LabeledContent("Waiting to upload", value: "\(sync.pendingCount)")
        }
        if sync.rejectedCount > 0 {
            Text("\(sync.rejectedCount) couldn't be uploaded and stay on this device. Edit them, or sync again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Button("Sync Now") { Task { await services.syncNow(isManual: true) } }
            .disabled(sync.state == .syncing)
    }

    private func deleteEverything() {
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                if let note = try await services.deleteEverything() {
                    notice = Notice(title: "Everything is deleted", text: note)
                }
            } catch is CancellationError {
                // The user closed the Apple dialog. Nothing was deleted.
            } catch {
                notice = Notice(
                    title: "Not deleted", text: "\(error.localizedDescription) Your data is still there."
                )
            }
        }
    }
}

#Preview {
    SettingsView().previewServices()
}
