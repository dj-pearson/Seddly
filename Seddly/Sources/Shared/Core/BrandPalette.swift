import Foundation

/// One brand colour in both appearances, as 0xRRGGBB. The website uses the
/// same values.
struct BrandColor: Equatable, Sendable {
    var light: UInt32
    var dark: UInt32
}

/// Plain numbers, so the contrast of every pair can be tested.
enum BrandPalette {
    /// Fills only. As text it is too dark for dark mode; use `accentText`.
    static let accent = BrandColor(light: 0x3F4FD6, dark: 0x5B68EA)
    static let accentText = BrandColor(light: 0x3F4FD6, dark: 0xA3ADFF)
    static let accentWash = BrandColor(light: 0xECEEFC, dark: 0x20243F)
    static let muted = BrandColor(light: 0x575A77, dark: 0xA7ABC6)
    static let mutedWash = BrandColor(light: 0xF1F2F8, dark: 0x2A2D42)
    static let overdue = BrandColor(light: 0xB3261E, dark: 0xFF9D94)
    static let overdueWash = BrandColor(light: 0xFBECEB, dark: 0x3A1C1C)
    static let fulfilled = BrandColor(light: 0x1C6B41, dark: 0x7FD6A3)
    static let fulfilledWash = BrandColor(light: 0xE7F4EC, dark: 0x143022)
    static let pending = BrandColor(light: 0x8A4B00, dark: 0xF0B768)
    static let pendingWash = BrandColor(light: 0xFBF0E0, dark: 0x35260F)
    /// Text on a selected list row. The selection is the app's tint,
    /// `accentText`, which is dark in light mode and pale in dark mode.
    static let selectedText = BrandColor(light: 0xFFFFFF, dark: 0x000000)

    /// WCAG 2 contrast ratio, from 1 to 21.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}
