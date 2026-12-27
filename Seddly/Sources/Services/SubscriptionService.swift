import Foundation
import Observation
import StoreKit

/// A subscription as the paywall shows it. Every price and period comes from
/// the App Store, so nothing here can disagree with what is charged.
struct SubscriptionPlan: Identifiable, Equatable, Sendable {
    enum Period: String, CaseIterable, Sendable {
        case monthly, yearly
    }

    var id: String
    var tier: SubscriptionTier
    var period: Period
    var price: Decimal
    /// Localised price, for example "$4.99".
    var displayPrice: String
    /// Localised price of a yearly plan per month. Nil for monthly plans.
    var monthlyEquivalent: String?
    /// "1 week" while this Apple ID can still use the free trial.
    var freeTrial: String?

    var priceWithPeriod: String {
        period == .monthly ? String(localized: "\(displayPrice) / month") : String(localized: "\(displayPrice) / year")
    }

    /// What happens after the tap, in the words App Review expects.
    var renewalTerms: String {
        let start = freeTrial.map { String(localized: "Free for \($0), then \(priceWithPeriod).") } ?? "\(priceWithPeriod)."
        let renewal = String(
            localized: "Renews automatically until you cancel. Cancel at least 24 hours before the period ends in your App Store account settings."
        )
        return "\(start) \(renewal)"
    }
}

/// StoreKit 2: which plans exist, what the user owns, buying and restoring.
@MainActor
@Observable
final class SubscriptionService {
    enum PlanLoad: Equatable {
        case notLoaded
        case loading
        case loaded
        /// Message to show next to a Try Again button.
        case failed(String)
    }

    enum PurchaseOutcome: Equatable {
        case purchased(SubscriptionTier)
        /// Waiting for approval, for example by a parent.
        case pending
        case cancelled
        case failed(String)

        /// Text for the user, or nil when they cancelled and expect nothing.
        var message: String? {
            switch self {
            case .purchased(let tier): String(localized: "You're on Seddly \(tier.displayName).")
            case .pending: String(localized: "Your purchase needs approval. It unlocks by itself once it's approved.")
            case .cancelled: nil
            case .failed(let reason): reason
            }
        }
    }

    enum RestoreOutcome: Equatable {
        case restored(SubscriptionTier)
        case nothingToRestore
        case cancelled
        case failed(String)

        var message: String? {
            switch self {
            case .restored(let tier): String(localized: "Your \(tier.displayName) subscription is active on this device.")
            case .nothingToRestore:
                String(localized: "No active subscription was found. Check that you're signed in to the App Store with the Apple ID you used to subscribe.")
            case .cancelled: nil
            case .failed(let reason): reason
            }
        }
    }

    private(set) var currentTier: SubscriptionTier
    private(set) var plans: [SubscriptionPlan] = []
    private(set) var planLoad: PlanLoad = .notLoaded
    /// Set when a paid tier ended or was lowered. The root view announces it.
    private(set) var downgradeMessage: String?

    var isSyncEnabled: Bool { currentTier == .proPlus }
    var isAIExtractionEnabled: Bool { currentTier >= .pro }

    /// Token attached to purchases. Injected so that a Keychain error surfaces.
    @ObservationIgnored private let accountToken: @Sendable () throws -> UUID
    /// False in a Release build without a backend: nothing it would sell works.
    @ObservationIgnored private let sellsPaidPlans: Bool
    @ObservationIgnored private var products: [String: Product] = [:]
    @ObservationIgnored private var updates: Task<Void, Never>?
    /// Runs whenever ownership may have changed: launch, purchase, renewal.
    @ObservationIgnored var entitlementsDidRefresh: @MainActor () -> Void = {}

    private static let productIDs = [
        AppConstants.SubscriptionProductID.proMonthly,
        AppConstants.SubscriptionProductID.proYearly,
        AppConstants.SubscriptionProductID.proPlusMonthly,
        AppConstants.SubscriptionProductID.proPlusYearly,
    ]

    init(
        accountToken: @escaping @Sendable () throws -> UUID = { try KeychainStore().appAccountToken() },
        sellsPaidPlans: Bool = AppConfiguration.sellsPaidPlans()
    ) {
        self.accountToken = accountToken
        self.sellsPaidPlans = sellsPaidPlans
        // Start from the last known tier, so a paying user never sees the free
        // version flash by while StoreKit answers.
        #if DEBUG
        if let tier = LaunchArguments.demoTier { AppGroupDefaults.lastKnownTier = tier }
        #endif
        currentTier = AppGroupDefaults.lastKnownTier ?? .free
    }

    /// Follows purchases made elsewhere, renewals and refunds. Call once.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handleUpdate(result)
            }
        }
    }

    private func handleUpdate(_ result: VerificationResult<Transaction>) async {
        await Self.finish(result)
        await refresh()
    }

    /// Finishes every transaction. One that fails verification unlocks
    /// nothing, but left unfinished it would come back on every launch.
    private static func finish(_ result: VerificationResult<Transaction>) async {
        switch result {
        case .verified(let transaction):
            await transaction.finish()
        case .unverified(let transaction, let error):
            AppLogger.general.error(
                "Unverified transaction \(transaction.id, privacy: .public) for \(transaction.productID, privacy: .public) finished without unlocking: \(error.localizedDescription, privacy: .public)"
            )
            await transaction.finish()
        }
    }

    // MARK: - Ownership

    /// Works offline: StoreKit answers from its signed local copy.
    func refresh() async {
        #if DEBUG
        if LaunchArguments.demoTier != nil { return }
        #endif
        var records: [EntitlementRecord] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result { records.append(await Self.record(transaction)) }
        }
        // A cancelled loop ends early. Without this, background time running out
        // would look like a subscription that ended.
        guard !Task.isCancelled else { return }
        apply(EntitlementRules.tier(from: records))
        entitlementsDidRefresh()
    }

    /// An expiry date in the past still grants access during a billing grace
    /// period. That is asked of the App Store only for such a transaction.
    private static func record(_ transaction: Transaction, now: Date = .now) async -> EntitlementRecord {
        var record = EntitlementRecord(
            productID: transaction.productID,
            expiresAt: transaction.expirationDate,
            revokedAt: transaction.revocationDate
        )
        if let expiresAt = transaction.expirationDate, expiresAt <= now {
            record.isInGracePeriod = await isInGracePeriod(transaction)
        }
        return record
    }

    private static func isInGracePeriod(_ transaction: Transaction) async -> Bool {
        guard let group = transaction.subscriptionGroupID else { return false }
        do {
            let statuses = try await Product.SubscriptionInfo.status(for: group)
            return statuses.contains { $0.state == .inGracePeriod }
        } catch {
            // Offline. `currentEntitlements` lists only what still grants
            // access, so the user keeps it until the App Store can be asked.
            AppLogger.general.notice("Grace period unknown: \(error.localizedDescription, privacy: .public)")
            return true
        }
    }

    func apply(_ tier: SubscriptionTier) {
        if case .downgraded(let from, let to) = EntitlementRules.change(from: AppGroupDefaults.lastKnownTier, to: tier) {
            downgradeMessage = Self.downgradeMessage(from: from, to: to)
        }
        AppGroupDefaults.lastKnownTier = tier
        currentTier = tier
    }

    static func downgradeMessage(from: SubscriptionTier, to: SubscriptionTier) -> String {
        String(
            localized: "Your \(from.displayName) subscription ended, so you're now on \(to.displayName). Everything you saved stays on this device. You can subscribe again in Settings."
        )
    }

    func dismissDowngradeMessage() { downgradeMessage = nil }

    /// Signed proof of the best current purchase, for the server.
    func currentPurchase() async -> String? {
        var owned: [(record: EntitlementRecord, jws: String)] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result {
                owned.append((await Self.record(transaction), result.jwsRepresentation))
            }
        }
        guard let best = EntitlementRules.best(owned.map(\.record)) else { return nil }
        return owned.first { $0.record == best }?.jws
    }

    // MARK: - Plans

    static let notSoldMessage = String(
        localized: "Pro and Pro+ are not available in this build. Everything on the Free plan works as usual."
    )

    func loadPlans() async {
        guard sellsPaidPlans else {
            AppLogger.general.fault("Paid plans hidden: this Release build has no backend configuration")
            plans = []
            planLoad = .failed(Self.notSoldMessage)
            return
        }
        #if DEBUG
        if LaunchArguments.hasDemoPlans {
            plans = UITestSupport.demoPlans
            planLoad = .loaded
            return
        }
        #endif
        guard planLoad != .loading else { return }
        planLoad = .loading
        do {
            let found = try await Product.products(for: Self.productIDs)
            var plans: [SubscriptionPlan] = []
            for product in found {
                if let plan = await Self.plan(for: product) { plans.append(plan) }
            }
            guard !plans.isEmpty else {
                planLoad = .failed(String(localized: "Subscriptions aren't available in the App Store right now. Try again later."))
                return
            }
            products = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.plans = plans.sorted { ($0.tier, $0.price) < ($1.tier, $1.price) }
            planLoad = .loaded
        } catch {
            planLoad = .failed(String(localized: "Couldn't load prices from the App Store. Check your connection and try again."))
        }
    }

    func plan(_ tier: SubscriptionTier, _ period: SubscriptionPlan.Period) -> SubscriptionPlan? {
        plans.first { $0.tier == tier && $0.period == period }
    }

    /// Whole percent saved by paying yearly, from the real prices.
    func yearlySaving(for tier: SubscriptionTier) -> Int? {
        guard let monthly = plan(tier, .monthly)?.price, let yearly = plan(tier, .yearly)?.price, monthly > 0 else {
            return nil
        }
        let share = NSDecimalNumber(decimal: (monthly * 12 - yearly) / (monthly * 12)).doubleValue
        let percent = Int((share * 100).rounded(.down))
        return percent > 0 ? percent : nil
    }

    private static func plan(for product: Product) async -> SubscriptionPlan? {
        let tier = EntitlementRules.tier(forProductID: product.id)
        guard tier > .free, let subscription = product.subscription else { return nil }
        let isYearly = subscription.subscriptionPeriod.unit == .year

        var trial: String?
        if let offer = subscription.introductoryOffer, offer.paymentMode == .freeTrial,
           await subscription.isEligibleForIntroOffer {
            trial = describe(offer.period)
        }
        return SubscriptionPlan(
            id: product.id,
            tier: tier,
            period: isYearly ? .yearly : .monthly,
            price: product.price,
            displayPrice: product.displayPrice,
            monthlyEquivalent: isYearly ? (product.price / 12).formatted(product.priceFormatStyle) : nil,
            freeTrial: trial
        )
    }

    private static func describe(_ period: Product.SubscriptionPeriod) -> String {
        // The App Store reports a one-week offer as either 1 week or 7 days.
        if period.unit == .day, period.value == 7 { return String(localized: "1 week") }
        return switch period.unit {
        case .day: String(localized: "\(period.value) days")
        case .week: String(localized: "\(period.value) weeks")
        case .month: String(localized: "\(period.value) months")
        case .year: String(localized: "\(period.value) years")
        @unknown default: period.unit.localizedDescription
        }
    }

    // MARK: - Buying

    func purchase(_ plan: SubscriptionPlan) async -> PurchaseOutcome {
        guard sellsPaidPlans else { return .failed(Self.notSoldMessage) }
        guard let product = products[plan.id] else {
            return .failed(String(localized: "This plan isn't available right now. Reopen this screen and try again."))
        }
        do {
            let token = try accountToken()
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refresh()
                return .purchased(max(currentTier, EntitlementRules.tier(forProductID: transaction.productID)))
            case .success(let result):
                // Unverified: nothing is unlocked, but it is finished so it
                // doesn't come back.
                await Self.finish(result)
                return .failed(
                    String(localized: "The App Store's receipt couldn't be verified, so nothing was unlocked. Tap Restore purchases, or contact Apple Support if you were charged.")
                )
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .failed(String(localized: "The App Store gave an unexpected answer. Tap Restore purchases to check the result."))
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed(Self.message(for: error))
        }
    }

    /// Asks the App Store for this Apple ID's purchases. May show a sign-in.
    func restore() async -> RestoreOutcome {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed(Self.message(for: error))
        }
        await refresh()
        return currentTier > .free ? .restored(currentTier) : .nothingToRestore
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case StoreKitError.networkError:
            String(localized: "The App Store couldn't be reached. Check your connection and try again.")
        case StoreKitError.notAvailableInStorefront, Product.PurchaseError.productUnavailable:
            String(localized: "This subscription isn't available in your country or region.")
        case Product.PurchaseError.purchaseNotAllowed:
            String(localized: "Purchases are turned off on this device. Check Screen Time restrictions in the Settings app.")
        default:
            String(localized: "The App Store couldn't finish: \(error.localizedDescription) Try again in a moment.")
        }
    }
}
