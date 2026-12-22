import StoreKit
import SwiftUI

/// The paywall. Prices, trials and savings come from the App Store.
struct SubscriptionView: View {
    @Environment(SubscriptionService.self) private var subscriptionService
    @State private var billingPeriod: SubscriptionPlan.Period = .yearly
    @State private var selectedTier: SubscriptionTier = .pro
    @State private var isWorking = false
    @State private var showsManageSubscriptions = false
    @State private var result: String?

    private var selectedPlan: SubscriptionPlan? { subscriptionService.plan(selectedTier, billingPeriod) }

    var body: some View {
        ScrollView {
            VStack(spacing: SeddlySpacing.xxl) {
                heroHeader

                featureShowcase
                    .padding(.top, -SeddlySpacing.xxl)

                switch subscriptionService.planLoad {
                case .notLoaded, .loading:
                    ProgressView("Loading prices…")
                        .padding(SeddlySpacing.xxl)
                case .failed(let message):
                    VStack(spacing: SeddlySpacing.lg) {
                        Text(message)
                            .multilineTextAlignment(.center)
                        Button("Try Again") { Task { await subscriptionService.loadPlans() } }
                            .buttonStyle(.bordered)
                    }
                    .padding()
                case .loaded:
                    billingToggle
                        .padding(.horizontal)

                    tierCards
                        .padding(.horizontal)

                    purchaseSection
                        .padding(.horizontal)
                }

                footerLinks
                    .padding(.bottom, SeddlySpacing.xxl)
            }
        }
        .background(Color(.systemGroupedBackground))
        .ignoresSafeArea(edges: .top)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if subscriptionService.currentTier > .free { selectedTier = subscriptionService.currentTier }
            if subscriptionService.planLoad != .loaded { await subscriptionService.loadPlans() }
        }
        .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
        .alert("Subscription", isPresented: Binding(read: { result != nil }, write: { if !$0 { result = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(result ?? "")
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        ZStack(alignment: .bottom) {
            SeddlyGradient.hero
                .frame(height: 280)
                .clipShape(
                    RoundedRectangle(cornerRadius: SeddlyRadius.sheet, style: .continuous)
                        .offset(y: 0)
                )

            VStack(spacing: SeddlySpacing.md) {
                ProBadge()
                    .padding(.bottom, SeddlySpacing.xs)

                Text("Unlock Your Full Ledger")
                    .font(SeddlyDisplayFont.display)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text("AI extraction. Unlimited commitments. Sync with Pro+.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, SeddlySpacing.xxl)
            }
            .padding(.bottom, SeddlySpacing.xxl + SeddlySpacing.xl)
        }
    }

    // MARK: - Feature Showcase

    private struct Showcase: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let benefit: String
    }

    private let features: [Showcase] = [
        .init(icon: "sparkles", title: "AI Extraction", benefit: "Finds who promised what, by when, in the text of your screenshots."),
        .init(icon: "infinity", title: "Unlimited Ledger", benefit: "Track as many open commitments as you need."),
        .init(icon: "icloud.and.arrow.up", title: "Cloud Sync", benefit: "Pro+: the same ledger on your iPhone and iPad."),
        .init(icon: "photo.stack", title: "Automatic Scan", benefit: "New screenshots are checked when you open Seddly."),
        .init(icon: "doc.text.magnifyingglass", title: "Dispute Summaries", benefit: "Pro+: a clear timeline for when you need to escalate.")
    ]

    private var featureShowcase: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SeddlySpacing.lg) {
                ForEach(features) { f in
                    VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                        ZStack {
                            Circle()
                                .fill(SeddlyGradient.hero)
                                .frame(width: 44, height: 44)
                            Image(systemName: f.icon)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                        }

                        Text(f.title)
                            .font(SeddlyDisplayFont.accent)
                            .foregroundStyle(.primary)

                        Text(f.benefit)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 0)
                    }
                    .padding(SeddlySpacing.lg)
                    .frame(width: 220, height: 180, alignment: .topLeading)
                    .background(SeddlyAdaptiveColors.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.large, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SeddlyRadius.large, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.12), lineWidth: 1)
                    )
                    .seddlyShadow(.card)
                    .proShimmer(speed: 3.2)
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: - Billing Toggle

    private var billingToggle: some View {
        HStack(spacing: 0) {
            ForEach(SubscriptionPlan.Period.allCases, id: \.self) { period in
                Button {
                    HapticsService.select()
                    withAnimation(SeddlyMotion.snappy) { billingPeriod = period }
                } label: {
                    HStack(spacing: 6) {
                        Text(period == .monthly ? "Monthly" : "Yearly")
                            .font(.subheadline.weight(.semibold))
                        if period == .yearly, let saving = subscriptionService.yearlySaving(for: selectedTier) {
                            Text("Save \(saving)%")
                                .font(.caption2.weight(.heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(billingPeriod == .yearly ? 0.25 : 0.15))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        billingPeriod == period
                            ? AnyShapeStyle(SeddlyGradient.hero)
                            : AnyShapeStyle(Color.clear)
                    )
                    .foregroundStyle(billingPeriod == period ? .white : .primary)
                    .clipShape(Capsule())
                }
            }
        }
        .padding(4)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(Capsule())
    }

    // MARK: - Tier Cards

    private var tierCards: some View {
        VStack(spacing: SeddlySpacing.lg) {
            if let plan = subscriptionService.plan(.pro, billingPeriod) {
                tierCard(
                    plan: plan,
                    tagline: "Seddly reads your screenshots for you",
                    highlights: [
                        "New screenshots checked automatically",
                        "Unlimited open commitments",
                        "AI extraction",
                    ]
                )
            }
            if let plan = subscriptionService.plan(.proPlus, billingPeriod) {
                tierCard(
                    plan: plan,
                    tagline: "Everything in Pro, plus sync and disputes",
                    highlights: [
                        "Sync between your devices",
                        "AI dispute summaries",
                        "API access",
                    ]
                )
            }
        }
    }

    private func tierCard(plan: SubscriptionPlan, tagline: String, highlights: [String]) -> some View {
        let tier = plan.tier
        let isSelected = selectedTier == tier
        let isCurrent = subscriptionService.currentTier == tier

        return Button {
            HapticsService.tap()
            withAnimation(SeddlyMotion.snappy) { selectedTier = tier }
        } label: {
            VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tier.displayName)
                        .font(SeddlyDisplayFont.accent)
                    if tier == .proPlus {
                        Image(systemName: "crown.fill")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.95, green: 0.78, blue: 0.25))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(plan.priceWithPeriod)
                            .font(.title3.weight(.bold))
                        if let monthly = plan.monthlyEquivalent {
                            Text("\(monthly) / month")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Text(tagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(highlights, id: \.self) { h in
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Text(h)
                            .font(.caption)
                    }
                }

                if let trial = plan.freeTrial, !isCurrent {
                    Text("\(trial) free")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(SeddlyColors.accentText)
                }

                if isCurrent {
                    Text("Current Plan")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15))
                        .foregroundStyle(.green)
                        .clipShape(Capsule())
                }
            }
            .padding(SeddlySpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SeddlyAdaptiveColors.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SeddlyRadius.large, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .seddlyShadow(isSelected ? .elevated : .card)
            .scaleEffect(isSelected ? 1.0 : 0.98)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Purchase

    @ViewBuilder
    private var purchaseSection: some View {
        VStack(spacing: SeddlySpacing.md) {
            Button {
                guard let selectedPlan else { return }
                Task { await purchase(selectedPlan) }
            } label: {
                HStack {
                    if isWorking {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(purchaseTitle)
                }
            }
            .buttonStyle(.seddlyPrimary)
            .disabled(isWorking || selectedPlan == nil)

            if let selectedPlan {
                Text(selectedPlan.renewalTerms)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var purchaseTitle: String {
        if selectedPlan?.freeTrial != nil { return "Start Free Trial" }
        return "Subscribe to \(selectedTier.displayName)"
    }

    private func purchase(_ plan: SubscriptionPlan) async {
        isWorking = true
        defer { isWorking = false }
        let outcome = await subscriptionService.purchase(plan)
        switch outcome {
        case .purchased: HapticsService.celebrate()
        case .failed: HapticsService.error()
        case .pending, .cancelled: break
        }
        result = outcome.message
    }

    private func restore() async {
        isWorking = true
        defer { isWorking = false }
        result = await subscriptionService.restore().message
    }

    // MARK: - Footer

    private var footerLinks: some View {
        VStack(spacing: SeddlySpacing.md) {
            Button("Restore Purchases") { Task { await restore() } }
                .disabled(isWorking)

            if subscriptionService.currentTier > .free {
                Button("Manage Subscription") { showsManageSubscriptions = true }
            }

            HStack(spacing: SeddlySpacing.xl) {
                Link("Terms", destination: AppConfiguration.termsURL)
                Link("Privacy", destination: AppConfiguration.privacyURL)
            }
        }
        .font(.footnote)
    }
}

#Preview {
    NavigationStack { SubscriptionView() }.previewServices()
}
