import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

@Suite("Design rules")
struct DesignRulesTests {
    /// System backgrounds the text appears on: plain, grouped, card, raised card.
    private static let surfaces: [BrandColor] = [
        .init(light: 0xFFFFFF, dark: 0x000000), .init(light: 0xF2F2F7, dark: 0x1C1C1E), .init(light: 0xFFFFFF, dark: 0x2C2C2E),
    ]

    private static let texts: [(String, BrandColor, BrandColor)] = [
        ("accent", BrandPalette.accentText, BrandPalette.accentWash),
        ("muted", BrandPalette.muted, BrandPalette.mutedWash),
        ("overdue", BrandPalette.overdue, BrandPalette.overdueWash),
        ("fulfilled", BrandPalette.fulfilled, BrandPalette.fulfilledWash),
        ("pending", BrandPalette.pending, BrandPalette.pendingWash),
    ]

    @Test("Text colours reach 4.5:1 on every background they are used on")
    func textContrast() {
        for (name, color, wash) in Self.texts {
            for surface in Self.surfaces + [wash] {
                #expect(BrandPalette.contrast(color.light, surface.light) >= 4.5, "\(name), light")
                #expect(BrandPalette.contrast(color.dark, surface.dark) >= 4.5, "\(name), dark")
            }
        }
    }

    @Test("White text is readable on the accent fill")
    func accentFill() {
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accent.light) >= 4.5)
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accent.dark) >= 4.5)
        #expect(abs(BrandPalette.contrast(0xFFFFFF, 0x000000) - 21) < 0.001)
    }

    @Test("One notice at a time, the most pressing first")
    func notices() {
        var inputs = LedgerNotice.Inputs(activeCount: 5, activeLimit: 5)
        #expect(LedgerNotice.current(inputs) == .freeLimit(active: 5))
        inputs.isMissingConnection = true
        #expect(LedgerNotice.current(inputs) == .offline)
        inputs.found = 2
        #expect(LedgerNotice.current(inputs) == .found(2))
        inputs.itemsToReview = 3
        #expect(LedgerNotice.current(inputs) == .review(3))
        inputs.textsToApprove = 1
        #expect(LedgerNotice.current(inputs) == .approveTexts(1))
        inputs.isProcessing = true
        #expect(LedgerNotice.current(inputs) == .processing)
        #expect(LedgerNotice.current(.init(activeCount: 4, activeLimit: 5)) == nil)
        #expect(LedgerNotice.current(.init(activeCount: 90, activeLimit: nil)) == nil)
    }

    @Test("Old finished items are hidden by plan; active ones never are")
    func history() {
        func isShown(_ status: CommitmentStatus, daysAgo: Int, _ tier: SubscriptionTier) -> Bool {
            let date = Clock.calendar.date(byAdding: .day, value: -daysAgo, to: Clock.reference) ?? .distantPast
            return HistoryRules.isShown(
                status: status, createdAt: date, tier: tier, now: Clock.reference, calendar: Clock.calendar
            )
        }
        #expect(isShown(.fulfilled, daysAgo: 30, .free))
        #expect(!isShown(.fulfilled, daysAgo: 31, .free))
        #expect(!isShown(.dismissed, daysAgo: 31, .free))
        for status in [CommitmentStatus.pending, .overdue, .disputed] { #expect(isShown(status, daysAgo: 900, .free)) }
        #expect(isShown(.fulfilled, daysAgo: 365, .pro))
        #expect(!isShown(.fulfilled, daysAgo: 366, .pro))
        #expect(isShown(.fulfilled, daysAgo: 5_000, .proPlus))
    }

    @Test("Day names", arguments: [
        (10, DeadlineRules.DayName.today), (11, .tomorrow), (9, .yesterday), (13, .weekday), (6, .weekday), (17, .date), (3, .date),
    ])
    func dayNames(_ day: Int, _ expected: DeadlineRules.DayName) {
        let name = DeadlineRules.dayName(
            for: Clock.date(2026, 3, day), now: Clock.reference, calendar: Clock.calendar
        )
        #expect(name == expected)
    }

    @Test("The rate counts only promises with an outcome")
    func rate() {
        #expect(AccountabilityScore(fulfilled: 0, overdue: 0).rate == nil)
        #expect(AccountabilityScore(fulfilled: 1, overdue: 3).rate == 0.25)
        #expect(AccountabilityScore(fulfilled: 0, overdue: 2).rate == 0)
        #expect(AccountabilityScore(fulfilled: 3, overdue: 0).rate == 1)
    }
}
