import SwiftUI

/// One row of the ledger.
struct CommitmentCardView: View {
    let commitment: LocalCommitment
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Increased on a selected row in an iPad column, which has the accent fill.
    @Environment(\.backgroundProminence) private var prominence
    @AppStorage(AppGroupDefaults.Key.lastViewed, store: AppGroupDefaults.store) private var lastViewed = 0.0

    /// Found by the app since the ledger was last looked at. An overdue item
    /// says so instead, which matters more.
    private var isNew: Bool {
        commitment.source != .manual && displayedStatus == .pending
            && commitment.createdAt.timeIntervalSinceReferenceDate > lastViewed
    }

    var body: some View {
        HStack(alignment: .top, spacing: SeddlySpacing.lg) {
            Capsule()
                .fill(SeddlyColors.status(displayedStatus))
                .frame(width: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
                line {
                    Text(commitment.entityName)
                        .font(.headline)
                } trailing: {
                    tag
                }
                Text(commitment.summary)
                    .font(.subheadline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                line {
                    Text(DeadlineText.text(for: commitment.deadline, status: commitment.status))
                        .fontWeight(commitment.isOverdue ? .semibold : nil)
                        .foregroundStyle(supporting(commitment.isOverdue ? SeddlyColors.overdue : SeddlyColors.muted))
                } trailing: {
                    Text(detail)
                        .monospacedDigit()
                        .foregroundStyle(supporting(SeddlyColors.muted))
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, SeddlySpacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ledger.row")
    }

    /// The status colours fall to about 2:1 on the selection's accent fill, so a
    /// selected row uses the system's foreground there, which is white.
    private func supporting(_ color: Color) -> AnyShapeStyle {
        prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(color)
    }

    /// Stored statuses are brought up to date when the app opens; this also
    /// covers a day that ends while it is open.
    private var displayedStatus: CommitmentStatus { commitment.isOverdue ? .overdue : commitment.status }

    @ViewBuilder
    private var tag: some View {
        if commitment.needsAIProcessing {
            TagView(String(localized: "To review"))
        } else if isNew {
            TagView(String(localized: "New"))
        } else {
            TagView(status: displayedStatus, customLabel: commitment.customStatusLabel)
        }
    }

    private var detail: String {
        if let amount = commitment.dollarAmount { return amount.asDollars }
        return commitment.category == .uncategorized ? "" : commitment.category.label
    }

    /// Side by side, or stacked when the text is very large.
    @ViewBuilder
    private func line(@ViewBuilder leading: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
                leading()
                trailing()
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                leading()
                Spacer(minLength: SeddlySpacing.md)
                trailing()
            }
        }
    }
}
