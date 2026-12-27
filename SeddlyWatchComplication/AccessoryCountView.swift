import SwiftUI
import WidgetKit

/// The count of overdue or open commitments, for the accessory families.
/// The watch complication and the iPhone Lock Screen widget both show it.
struct AccessoryCountView: View {
    let overdueCount: Int
    let openCount: Int
    /// The most urgent item, shown by the rectangular family. Nil when there is
    /// none or when App Lock hides names.
    var urgentName: String?
    var urgentSummary: String?
    @Environment(\.widgetFamily) private var family

    private var isOverdue: Bool { overdueCount > 0 }
    private var count: Int { isOverdue ? overdueCount : openCount }
    private var tint: Color { isOverdue ? SeddlyColors.overdue : .primary }

    private var countText: Text { isOverdue ? Text("\(count) overdue") : Text("\(count) open") }

    var body: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline: countText
        #if os(watchOS)
        case .accessoryCorner: corner
        #endif
        default: circular
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(count, format: .number)
                    .font(.title2.bold())
                    .foregroundStyle(tint)
                    .widgetAccentable()
                Text(isOverdue ? "overdue" : "open")
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(SeddlyColors.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(countText)
    }

    private var rectangular: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                countText
                    .font(.headline)
                    .foregroundStyle(tint)
                    .widgetAccentable()
                if let urgentName {
                    Text(urgentName)
                        .font(.caption)
                }
                if let urgentSummary {
                    Text(urgentSummary)
                        .font(.caption2)
                        .foregroundStyle(SeddlyColors.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    #if os(watchOS)
    private var corner: some View {
        Text(count, format: .number)
            .font(.title.bold())
            .foregroundStyle(tint)
            .widgetAccentable()
            .widgetLabel(isOverdue ? "overdue" : "open")
    }
    #endif
}
