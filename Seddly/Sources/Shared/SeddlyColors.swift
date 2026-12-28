import SwiftUI

extension Color {
    init(_ brand: BrandColor) {
        #if os(watchOS)
        // The watch is always dark, and has no dynamic colours.
        self.init(rgb: brand.dark)
        #else
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? brand.dark : brand.light)
        })
        #endif
    }

    private init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255
        )
    }
}

#if !os(watchOS)
extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: 1
        )
    }
}
#endif

/// Text and symbol colours, each with a pale background ("wash") it is
/// readable on. For filled controls use `Color.accentColor`.
enum SeddlyColors {
    static let accentText = Color(BrandPalette.accentText)
    static let accentWash = Color(BrandPalette.accentWash)
    /// For supporting text. The system's `.secondary` is too faint to read
    /// for many people.
    static let muted = Color(BrandPalette.muted)
    static let mutedWash = Color(BrandPalette.mutedWash)
    static let overdue = Color(BrandPalette.overdue)
    static let fulfilled = Color(BrandPalette.fulfilled)
    static let pending = Color(BrandPalette.pending)
    /// For every line of a selected list row.
    static let selectedText = Color(BrandPalette.selectedText)

    static func status(_ status: CommitmentStatus) -> Color {
        switch status {
        case .pending: pending
        case .fulfilled: fulfilled
        case .overdue: overdue
        case .disputed: accentText
        case .dismissed: muted
        }
    }

    static func wash(_ status: CommitmentStatus) -> Color {
        switch status {
        case .pending: Color(BrandPalette.pendingWash)
        case .fulfilled: Color(BrandPalette.fulfilledWash)
        case .overdue: Color(BrandPalette.overdueWash)
        case .disputed: accentWash
        case .dismissed: mutedWash
        }
    }
}
