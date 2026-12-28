import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

@Suite("Accessibility rules")
struct AccessibilityRulesTests {
    @Test("Work that starts or finishes is announced")
    func announcements() {
        #expect(LedgerNotice.announcement(from: nil, to: .processing) == "Reading screenshots…")
        #expect(LedgerNotice.announcement(from: .processing, to: .found(2))?.contains("2") == true)
        #expect(LedgerNotice.announcement(from: .processing, to: nil) == "Finished reading screenshots")
        #expect(LedgerNotice.announcement(from: .processing, to: .offline) == "Finished reading screenshots")
        #expect(LedgerNotice.announcement(from: .processing, to: .review(3))?.contains("3") == true)
    }

    @Test("Notices that were already there or only inform are not announced")
    func quietNotices() {
        #expect(LedgerNotice.announcement(from: .processing, to: .processing) == nil)
        #expect(LedgerNotice.announcement(from: .found(1), to: .found(1)) == nil)
        #expect(LedgerNotice.announcement(from: nil, to: .offline) == nil)
        #expect(LedgerNotice.announcement(from: nil, to: .review(2)) == nil)
        #expect(LedgerNotice.announcement(from: .offline, to: nil) == nil)
    }

    @Test("The undo bar stays while VoiceOver or Switch Control runs")
    func undoLifetime() {
        #expect(LedgerNotice.undoLifetime(isVoiceOverRunning: false, isSwitchControlRunning: false) == .seconds(10))
        #expect(LedgerNotice.undoLifetime(isVoiceOverRunning: true, isSwitchControlRunning: false) == nil)
        #expect(LedgerNotice.undoLifetime(isVoiceOverRunning: false, isSwitchControlRunning: true) == nil)
    }

    @Test("White text on the watch's swipe button is readable")
    func watchSwipeTint() {
        // The watch shows the dark value of every colour.
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accent.dark) >= 4.5)
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accentText.dark) < 4.5)
    }

    @Test("A selected ledger row on iPad stays readable on the accent selection")
    func selectedRowText() {
        // The selection is the accent fill. The status colours vanish on it,
        // so CommitmentCardView uses the system foreground, white, there.
        for text in [BrandPalette.overdue, BrandPalette.muted] {
            #expect(BrandPalette.contrast(text.light, BrandPalette.accent.light) < 3)
            #expect(BrandPalette.contrast(text.dark, BrandPalette.accent.dark) < 3)
        }
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accent.light) >= 4.5)
        #expect(BrandPalette.contrast(0xFFFFFF, BrandPalette.accent.dark) >= 4.5)
    }
}
