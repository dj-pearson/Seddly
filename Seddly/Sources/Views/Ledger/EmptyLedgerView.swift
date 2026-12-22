import SwiftUI

struct EmptyLedgerView: View {
    let onAdd: () -> Void
    let onScan: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var access = PhotoLibraryService.access()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SeddlySpacing.xxl) {
                VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                    Text("No promises yet")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Add one by hand, or let Seddly find them in your screenshots. It reads them on this device.")
                        .foregroundStyle(SeddlyColors.muted)
                }

                VStack(spacing: SeddlySpacing.lg) {
                    Button("Add a commitment", action: onAdd)
                        .buttonStyle(.seddlyPrimary)
                        .accessibilityIdentifier("ledger.empty.add")
                    scanButton
                }

                VStack(alignment: .leading, spacing: SeddlySpacing.xl) {
                    ExplanationRow(
                        icon: "square.and.arrow.up", title: "Share a screenshot",
                        detail: "In Photos or right after taking it, tap Share and choose Seddly. This needs no photo access."
                    )
                    ExplanationRow(
                        icon: "doc.on.clipboard", title: "Paste a message",
                        detail: "Copy the text of a conversation, tap Add a commitment, then Paste."
                    )
                }
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(SeddlySpacing.xxl)
        }
        .task { access = PhotoLibraryService.access() }
    }

    @ViewBuilder
    private var scanButton: some View {
        if access == .denied {
            Button("Allow photo access in Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.seddlySecondary)
        } else {
            Button("Scan existing screenshots", action: onScan)
                .buttonStyle(.seddlySecondary)
        }
    }
}

#Preview {
    EmptyLedgerView(onAdd: {}, onScan: {})
}
