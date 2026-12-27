import SwiftUI

struct DisputeSummaryView: View {
    let summary: DisputeSummary
    @Environment(\.dismiss) private var dismiss
    @State private var pdf: URL?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SeddlySpacing.xl) {
                    if let problem = summary.problem {
                        FormMessage(
                            text: String(localized: "\(problem) This version was made on your device."), kind: .warning
                        )
                    }
                    Text("Dispute summary: \(summary.entityName)")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if summary.isWrittenByAI {
                        Label("Written by AI (Anthropic Claude). Check it before you rely on it.", systemImage: "sparkles")
                            .font(.subheadline)
                            .foregroundStyle(SeddlyColors.muted)
                    }
                    Text(summary.text)
                        .textSelection(.enabled)
                    Divider()
                    Text(DisputePDF.footer(for: summary))
                        .font(.footnote)
                        .foregroundStyle(SeddlyColors.muted)
                    if let problem { FormMessage(text: problem) }
                    if let pdf {
                        ShareLink(item: pdf) { Text("Share PDF") }
                            .buttonStyle(.seddlyPrimary)
                    }
                    // The label travels with the text.
                    ShareLink(item: summary.text + "\n\n" + DisputePDF.footer(for: summary)) { Text("Share as text") }
                        .buttonStyle(.seddlySecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(SeddlySpacing.xl)
            }
            .navigationTitle("Dispute summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                do {
                    pdf = try DisputePDF.write(summary)
                } catch {
                    problem = String(
                        localized: "The PDF couldn't be made: \(error.localizedDescription) Free up some storage and open this again."
                    )
                }
            }
        }
    }
}
