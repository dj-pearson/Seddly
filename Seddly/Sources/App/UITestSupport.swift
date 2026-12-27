#if DEBUG
import Foundation
import SwiftData

/// Prepares the app for `SeddlyUITests`. See `LaunchArguments`.
@MainActor
enum UITestSupport {
    static func resetSettings() {
        let domains = [Bundle.main.bundleIdentifier, AppConstants.appGroupIdentifier]
        for domain in domains.compactMap(\.self) {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
    }

    private struct Sample {
        let name: String
        let promise: String
        let dueInDays: Int?
        var status = CommitmentStatus.pending
        let ageInDays: Int
    }

    private static let samples = [
        Sample(name: "Northside Rentals", promise: "Fix the heater", dueInDays: -2, ageInDays: 5),
        Sample(name: "Northside Rentals", promise: "Repair the front door", dueInDays: -9, status: .fulfilled, ageInDays: 12),
        Sample(name: "Alex Doe", promise: "Send the signed lease", dueInDays: 3, ageInDays: 1),
        Sample(name: "Old Harbor Movers", promise: "Refund the deposit", dueInDays: nil, status: .fulfilled, ageInDays: 45),
    ]

    static func addSamples(in context: ModelContext, store: CommitmentStore) throws {
        func day(_ offset: Int) -> Date? { Calendar.current.date(byAdding: .day, value: offset, to: .now) }
        for sample in samples {
            let commitment = try store.add(CommitmentDraft(
                entityName: sample.name, summary: sample.promise, fullText: sample.promise,
                deadline: sample.dueInDays.flatMap(day), source: .manual
            ), in: context)
            store.update(commitment) {
                if sample.status != .pending { $0.status = sample.status }
                $0.createdAt = day(-sample.ageInDays) ?? .now
            }
        }
    }

    // MARK: - Store screenshots

    private struct Demo {
        let name: String
        let promise: String
        var dueInDays: Int?
        var status = CommitmentStatus.pending
        let ageInDays: Int
        var category = CommitmentCategory.uncategorized
        var amount: Decimal?
        var source = CommitmentSource.manual
        var text: String?
        var reasoning: String?
        var confidence = 0
        var needsReview = false
        var notes: String?
    }

    /// Made-up people and companies for `StoreScreenshotTests`. Northside
    /// Rentals has a record worth a profile; the Brightline refund came from a
    /// shared message; two screenshots wait for review.
    private static let demo = [
        Demo(name: "Northside Rentals", promise: "Fix the heater in unit 4B", dueInDays: -3, ageInDays: 9, category: .housing,
             notes: "Also reported it on the tenant portal."),
        Demo(name: "Northside Rentals", promise: "Send the lease renewal", dueInDays: 6, ageInDays: 2, category: .housing),
        Demo(name: "Northside Rentals", promise: "Repair the front door lock", status: .fulfilled, ageInDays: 34,
             category: .housing),
        Demo(name: "Northside Rentals", promise: "Replace the smoke alarm batteries", status: .fulfilled,
             ageInDays: 60, category: .housing),
        Demo(name: "Northside Rentals", promise: "Repaint the stairwell", status: .fulfilled, ageInDays: 130,
             category: .housing),
        Demo(name: "Northside Rentals", promise: "Clear the gutters", status: .fulfilled, ageInDays: 210,
             category: .housing),
        Demo(
            name: "Brightline Movers", promise: "Refund the damage deposit", dueInDays: 2, ageInDays: 1, category: .purchases,
            amount: 240, source: .shareSheet,
            text: "Hi Sam, sorry again about the scratched dresser. We'll refund the $240 damage deposit to your card this week. – Mara, Brightline Movers",
            reasoning: "A clear promise with an amount and a time: refund $240 this week.", confidence: 9,
            notes: "Took photos of the dresser on moving day."
        ),
        Demo(name: "Dana Whitfield Design", promise: "Pay invoice #1042 for the logo work", dueInDays: 9, ageInDays: 4,
             category: .freelance, amount: 1850),
        Demo(name: "Coastal Health Clinic", promise: "Send the corrected bill", dueInDays: 1, ageInDays: 6, category: .medical),
        Demo(name: "Summit Auto Insurance", promise: "Call back about the windshield claim", dueInDays: 4, ageInDays: 3,
             category: .insurance),
        Demo(name: "Jordan", promise: "Return the camera lens", status: .fulfilled, ageInDays: 14,
             category: .personal),
        Demo(
            name: "Greenleaf Landscaping", promise: "Finish the back fence", dueInDays: 3, ageInDays: 0,
            category: .housing, source: .auto, text: "We should be able to come by later this week and finish the back fence.",
            reasoning: "\"Should be able to\" is softer than a promise, so it's yours to decide.", confidence: 6,
            needsReview: true
        ),
        Demo(
            name: "Parcelway", promise: "Refund the delivery fee", ageInDays: 0, category: .purchases, amount: 12.99,
            source: .auto, text: "We're sorry your order arrived late. A refund of $12.99 for the delivery fee is on its way.",
            reasoning: "Names an amount, but no date.", confidence: 7, needsReview: true
        ),
        Demo(
            name: "Riverside Dental", promise: "Send the insurance paperwork", ageInDays: 0, category: .medical,
            source: .auto, text: "I'll get the insurance paperwork over to you once the claim is filed.",
            reasoning: "Waits on the claim being filed first.", confidence: 5, needsReview: true
        ),
    ]

    /// The prices and trials in `Seddly.storekit`, for `--demo-plans`.
    static let demoPlans: [SubscriptionPlan] = [
        (AppConstants.SubscriptionProductID.proMonthly, SubscriptionTier.pro, SubscriptionPlan.Period.monthly, Decimal(string: "4.99")),
        (AppConstants.SubscriptionProductID.proYearly, .pro, .yearly, Decimal(string: "39.99")),
        (AppConstants.SubscriptionProductID.proPlusMonthly, .proPlus, .monthly, Decimal(string: "9.99")),
        (AppConstants.SubscriptionProductID.proPlusYearly, .proPlus, .yearly, Decimal(string: "79.99")),
    ].map { id, tier, period, price in
        let price = price ?? 0
        let style = Decimal.FormatStyle.Currency(code: "USD")
        return SubscriptionPlan(
            id: id, tier: tier, period: period, price: price, displayPrice: price.formatted(style),
            monthlyEquivalent: period == .yearly ? (price / 12).formatted(style) : nil,
            freeTrial: String(localized: "1 week")
        )
    }

    static func addDemoData(in context: ModelContext, store: CommitmentStore) throws {
        func day(_ offset: Int) -> Date? { Calendar.current.date(byAdding: .day, value: offset, to: .now) }
        for demo in demo {
            let commitment = try store.add(CommitmentDraft(
                entityName: demo.name, summary: demo.promise, fullText: demo.text ?? demo.promise,
                deadline: demo.dueInDays.flatMap(day), dollarAmount: demo.amount, confidence: demo.confidence,
                reasoning: demo.reasoning, source: demo.source, category: demo.category,
                screenshotDate: demo.source == .manual ? nil : day(-demo.ageInDays), notes: demo.notes,
                needsReview: demo.needsReview
            ), in: context)
            store.update(commitment) {
                if demo.status != .pending { $0.status = demo.status }
                $0.createdAt = day(-demo.ageInDays) ?? .now
            }
        }
    }
}
#endif
