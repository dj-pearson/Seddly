import SwiftData
import SwiftUI

struct PrivacyAuditView: View {
    @Query(sort: \PrivacyAuditEntry.timestamp, order: .reverse) private var entries: [PrivacyAuditEntry]

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView(
                    "Nothing was sent", systemImage: "hand.raised",
                    description: Text("Text you send to the AI and items you sync are listed here.")
                )
            } else {
                Section {
                    LabeledContent("Times", value: entries.count, format: .number)
                    LabeledContent(
                        "Characters sent to the AI", value: entries.reduce(0) { $0 + $1.textLengthSent }, format: .number
                    )
                } header: {
                    Text("In total")
                } footer: {
                    Text("Requests about your account and subscription contain none of your content and aren't listed.")
                }
                Section("Log") {
                    ForEach(entries, content: row)
                }
            }
        }
        .navigationTitle("What was sent")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: PrivacyAuditService.report(on: entries)) {
                    Label("Share this log", systemImage: "square.and.arrow.up")
                }
                .disabled(entries.isEmpty)
            }
        }
    }

    private func row(_ entry: PrivacyAuditEntry) -> some View {
        Label {
            VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
                Text(entry.eventType.label)
                    .font(.subheadline.weight(.semibold))
                Text(entry.dataSummary)
                    .font(.subheadline)
                Text("To \(entry.destination), \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(SeddlyColors.muted)
            }
        } icon: {
            Image(systemName: entry.eventType.icon)
                .foregroundStyle(SeddlyColors.accentText)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { PrivacyAuditView() }.previewServices()
}
