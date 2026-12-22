import ActivityKit
import SwiftUI
import WidgetKit

/// The commitment due next, on the Lock Screen and in the Dynamic Island.
/// LiveActivityService in the app starts, updates and ends it.
struct CommitmentLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CommitmentActivityAttributes.self) { context in
            lockScreen(context: context)
                .activityBackgroundTint(Color(.systemBackground))
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(context.attributes.entityName, systemImage: "person.fill")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.state.deadline, style: .timer)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(isOverdue(context) ? SeddlyColors.overdue : SeddlyColors.pending)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.summary)
                        .font(.caption)
                        .foregroundStyle(SeddlyColors.muted)
                        .lineLimit(2)
                }
            } compactLeading: {
                Image(systemName: "clock.badge.exclamationmark")
                    .accessibilityLabel(isOverdue(context) ? "Overdue commitment" : "Next deadline")
                    .foregroundStyle(isOverdue(context) ? SeddlyColors.overdue : SeddlyColors.pending)
            } compactTrailing: {
                Text(context.state.deadline, style: .timer)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "clock.badge.exclamationmark")
                    .accessibilityLabel(isOverdue(context) ? "Overdue commitment" : "Next deadline")
                    .foregroundStyle(isOverdue(context) ? SeddlyColors.overdue : SeddlyColors.pending)
            }
            .widgetURL(url(context))
        }
    }

    private func url(_ context: ActivityViewContext<CommitmentActivityAttributes>) -> URL? {
        UUID(uuidString: context.attributes.commitmentID).flatMap { DeepLink.url(forCommitment: $0) }
    }

    private func isOverdue(
        _ context: ActivityViewContext<CommitmentActivityAttributes>
    ) -> Bool {
        context.state.deadline < .now
    }

    @ViewBuilder
    private func lockScreen(
        context: ActivityViewContext<CommitmentActivityAttributes>
    ) -> some View {
        let overdue = context.state.deadline < .now
        HStack(spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .font(.title2)
                .foregroundStyle(SeddlyColors.accentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.attributes.entityName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(context.state.summary)
                    .font(.caption)
                    .foregroundStyle(SeddlyColors.muted)
                    .lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(overdue ? "Overdue" : "Due in")
                    .font(.caption)
                    .foregroundStyle(SeddlyColors.muted)
                Text(context.state.deadline, style: .timer)
                    .monospacedDigit()
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(overdue ? SeddlyColors.overdue : SeddlyColors.pending)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .widgetURL(url(context))
    }
}
