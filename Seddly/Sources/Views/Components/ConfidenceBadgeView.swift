import SwiftUI

/// How sure the detection was. Nothing for items added by hand.
struct ConfidenceBadgeView: View {
    let score: Int

    var body: some View {
        if score > 0 {
            TagView(label, color: SeddlyColors.muted, wash: SeddlyColors.mutedWash)
                .accessibilityLabel("Detection: \(label), \(score) out of 10")
        }
    }

    private var label: String {
        switch score {
        case 8...: String(localized: "Clear match")
        case 5...7: String(localized: "Likely match")
        default: String(localized: "Unclear match")
        }
    }
}

#Preview {
    HStack {
        ConfidenceBadgeView(score: 9)
        ConfidenceBadgeView(score: 6)
        ConfidenceBadgeView(score: 3)
    }
}
