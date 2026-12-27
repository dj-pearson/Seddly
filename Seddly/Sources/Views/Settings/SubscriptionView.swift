import StoreKit
import SwiftUI

/// The paywall. Prices, trials and savings come from the App Store, and the
/// benefits are only what the app does for each plan.
struct SubscriptionView: View {
    @Environment(SubscriptionService.self) private var subscription
    @State private var period: SubscriptionPlan.Period = .yearly
    @State private var tier: SubscriptionTier = .pro
    @State private var work: Work?
    @State private var showsManageSubscriptions = false
    @State private var result: String?

    private enum Work { case purchasing, restoring }
    private var isWorking: Bool { work != nil }

    private var selectedPlan: SubscriptionPlan? { subscription.plan(tier, period) }
    private var isCurrent: Bool { subscription.currentTier == tier }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SeddlySpacing.xxl) {
                header
                switch subscription.planLoad {
                case .notLoaded, .loading:
                    ProgressView("Loading prices…")
                        .frame(maxWidth: .infinity)
                case .failed(let message):
                    FormMessage(text: message)
                    Button("Try again") { Task { await subscription.loadPlans() } }
                        .buttonStyle(.seddlySecondary)
                case .loaded:
                    periodPicker
                    planCards
                    purchaseSection
                }
                freePlan
                links
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(SeddlySpacing.xl)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Plans")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if subscription.currentTier > .free { tier = subscription.currentTier }
            if subscription.planLoad != .loaded { await subscription.loadPlans() }
        }
        .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
        .alert("Subscription", isPresented: Binding(read: { result != nil }, write: { if !$0 { result = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(result ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.md) {
            Text("Let Seddly find the promises")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Pro checks your new screenshots when you open the app. Pro+ also keeps your devices in sync and writes dispute summaries.")
                .foregroundStyle(SeddlyColors.muted)
        }
    }

    // MARK: - Plans

    private var periodPicker: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.md) {
            Picker("Billing", selection: $period) {
                Text("Monthly").tag(SubscriptionPlan.Period.monthly)
                Text("Yearly").tag(SubscriptionPlan.Period.yearly)
            }
            .pickerStyle(.segmented)
            if let saving = subscription.yearlySaving(for: tier) {
                Text("Yearly costs \(saving.formatted(.percent)) less than twelve months.")
                    .font(.footnote)
                    .foregroundStyle(SeddlyColors.muted)
            }
        }
    }

    private var planCards: some View {
        VStack(spacing: SeddlySpacing.lg) {
            ForEach([SubscriptionTier.pro, .proPlus], id: \.self) { tier in
                if let plan = subscription.plan(tier, period) {
                    PlanCard(
                        plan: plan, isSelected: self.tier == tier, isCurrent: subscription.currentTier == tier
                    ) { self.tier = tier }
                }
            }
        }
    }

    private var purchaseSection: some View {
        VStack(spacing: SeddlySpacing.md) {
            if isCurrent {
                Button("Manage subscription") { showsManageSubscriptions = true }
                    .buttonStyle(.seddlySecondary)
            } else {
                Button {
                    guard let selectedPlan else { return }
                    Task { await purchase(selectedPlan) }
                } label: {
                    if work == .purchasing {
                        HStack(spacing: SeddlySpacing.md) {
                            ProgressView()
                                .tint(.white)
                                .accessibilityHidden(true)
                            Text("Purchasing…")
                        }
                    } else if let trial = selectedPlan?.freeTrial {
                        Text("Try \(tier.displayName) free for \(trial)")
                    } else {
                        Text("Subscribe to \(tier.displayName)")
                    }
                }
                .buttonStyle(.seddlyPrimary)
                .disabled(isWorking || selectedPlan == nil)
                .accessibilityIdentifier("plans.buy")
                if let selectedPlan {
                    Text(selectedPlan.renewalTerms)
                        .font(.footnote)
                        .foregroundStyle(SeddlyColors.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var freePlan: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.md) {
            Text("Always free")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("\(AppConstants.maxFreeCommitments) active promises at a time, added by hand or from the share sheet, with reminders. Found on your device, without an account.")
                .font(.subheadline)
                .foregroundStyle(SeddlyColors.muted)
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
            Button { Task { await restore() } } label: {
                if work == .restoring { Text("Restoring purchases…") } else { Text("Restore purchases") }
            }
                .disabled(isWorking)
                .frame(minHeight: SeddlySize.target)
            if subscription.currentTier > .free, !isCurrent {
                Button("Manage subscription") { showsManageSubscriptions = true }
                    .frame(minHeight: SeddlySize.target)
            }
            Link("Terms of service", destination: AppConfiguration.termsURL)
                .frame(minHeight: SeddlySize.target)
            Link("Terms of Use (EULA)", destination: AppConfiguration.appleEULAURL)
                .frame(minHeight: SeddlySize.target)
            Link("Privacy policy", destination: AppConfiguration.privacyPolicyURL)
                .frame(minHeight: SeddlySize.target)
        }
        .font(.subheadline)
        .foregroundStyle(SeddlyColors.accentText)
    }

    // MARK: - Buying

    private func purchase(_ plan: SubscriptionPlan) async {
        work = .purchasing
        defer { work = nil }
        let outcome = await subscription.purchase(plan)
        switch outcome {
        case .purchased: HapticsService.success()
        case .failed: HapticsService.error()
        case .pending, .cancelled: break
        }
        result = outcome.message
    }

    private func restore() async {
        work = .restoring
        defer { work = nil }
        result = await subscription.restore().message
    }
}

private struct PlanCard: View {
    let plan: SubscriptionPlan
    let isSelected: Bool
    let isCurrent: Bool
    let action: () -> Void

    private var benefits: [LocalizedStringKey] {
        plan.tier == .proPlus ? [
            "Everything in Pro",
            "The same ledger on all your devices",
            "Dispute summaries written by AI, as a PDF",
            "Letters and API access",
            "Your full history",
        ] : [
            "New screenshots checked when you open Seddly",
            "AI finds who promised what, by when",
            "No limit on open promises",
            "One year of finished promises",
        ]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text(plan.tier.displayName)
                        .font(.headline)
                    if isCurrent { TagView(String(localized: "Your plan")) }
                    Spacer(minLength: SeddlySpacing.md)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? SeddlyColors.accentText : SeddlyColors.muted)
                        .accessibilityHidden(true)
                }
                Text(plan.priceWithPeriod)
                    .font(.title3.weight(.semibold))
                if let monthly = plan.monthlyEquivalent {
                    Text("\(monthly) per month")
                        .font(.footnote)
                        .foregroundStyle(SeddlyColors.muted)
                }
                ForEach(benefits.indices, id: \.self) { index in
                    Label {
                        Text(benefits[index])
                    } icon: {
                        Image(systemName: "checkmark")
                            .foregroundStyle(SeddlyColors.fulfilled)
                    }
                    .font(.subheadline)
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.primary)
            .padding(SeddlySpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
            .overlay {
                RoundedRectangle(cornerRadius: SeddlyRadius.medium)
                    .stroke(isSelected ? SeddlyColors.accentText : Color(.separator), lineWidth: isSelected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    NavigationStack { SubscriptionView() }.previewServices()
}
