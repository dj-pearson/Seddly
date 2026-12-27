import Foundation
import StoreKitTest
import Testing
@testable import Seddly

private final class BundleMarker {}

@MainActor
@Suite("Subscriptions", .serialized)
struct SubscriptionServiceTests {
    @Test("Each result of a purchase has its own message, and cancelling has none")
    func purchaseMessages() {
        typealias Outcome = SubscriptionService.PurchaseOutcome
        let outcomes: [Outcome] = [.purchased(.pro), .purchased(.proPlus), .pending, .failed("No connection")]
        #expect(Set(outcomes.compactMap(\.message)).count == outcomes.count)
        #expect(Outcome.cancelled.message == nil)
    }

    @Test("Each result of a restore has its own message, and cancelling has none")
    func restoreMessages() {
        typealias Outcome = SubscriptionService.RestoreOutcome
        let outcomes: [Outcome] = [.restored(.pro), .nothingToRestore, .failed("No connection")]
        #expect(Set(outcomes.compactMap(\.message)).count == outcomes.count)
        #expect(Outcome.cancelled.message == nil)
    }

    @Test("Without a backend the paid plans are hidden and can't be bought")
    func notSold() async {
        let service = SubscriptionService(accountToken: { UUID() }, sellsPaidPlans: false)
        await service.loadPlans()
        #expect(service.planLoad == .failed(SubscriptionService.notSoldMessage))
        #expect(service.plans.isEmpty)
        let plan = SubscriptionPlan(
            id: AppConstants.SubscriptionProductID.proMonthly, tier: .pro, period: .monthly, price: 4.99,
            displayPrice: "$4.99", monthlyEquivalent: nil, freeTrial: nil
        )
        #expect(await service.purchase(plan) == .failed(SubscriptionService.notSoldMessage))
    }

    @Test("Terms name the price, the period and the trial")
    func renewalTerms() {
        let plan = SubscriptionPlan(
            id: "x", tier: .pro, period: .yearly, price: 49.99, displayPrice: "$49.99",
            monthlyEquivalent: nil, freeTrial: "1 week"
        )
        #expect(plan.renewalTerms.contains("Free for 1 week, then $49.99 / year"))
    }

    @Test("Losing a subscription says which one ended")
    func downgrade() {
        let message = SubscriptionService.downgradeMessage(from: .proPlus, to: .free)
        #expect(message.contains("Pro+"))
        #expect(message.contains("Free"))
    }

    @Test("A check that is cancelled halfway doesn't end a subscription")
    func cancelledCheck() async {
        AppGroupDefaults.lastKnownTier = .pro
        defer { AppGroupDefaults.lastKnownTier = nil }
        let service = SubscriptionService()
        let check = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await service.refresh()
        }
        await check.value
        #expect(service.currentTier == .pro)
        #expect(service.downgradeMessage == nil)
    }

    @Test("Plans, prices and a purchase through a StoreKit test session")
    func testSession() async throws {
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "Seddly", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer {
            session.clearTransactions()
            AppGroupDefaults.lastKnownTier = nil
        }

        let token = UUID()
        let service = SubscriptionService(accountToken: { token })
        await service.loadPlans()
        #expect(service.planLoad == .loaded)
        #expect(service.plans.count == 4)
        #expect(service.plan(.pro, .yearly)?.freeTrial != nil)
        #expect(service.plan(.pro, .monthly)?.freeTrial != nil)

        let plan = try #require(service.plan(.pro, .yearly))
        #expect(await service.purchase(plan) == .purchased(.pro))
        #expect(service.currentTier == .pro)
        #expect(await service.currentPurchase() != nil)
    }
}
