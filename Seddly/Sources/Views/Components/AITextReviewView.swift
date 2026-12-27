import SwiftUI

/// Shows the text of one screenshot before it may be sent to the AI.
struct AITextReviewView: View {
    /// Called with the text to send, or nil to save it without AI.
    let onFinish: (String?) -> Void
    @State private var text: String
    @State private var isConfirmingDiscard = false
    @Environment(\.dismiss) private var dismiss
    private let originalText: String

    init(text: String, onFinish: @escaping (String?) -> Void) {
        self.onFinish = onFinish
        originalText = text
        _text = State(initialValue: text)
    }

    /// "Later" keeps the screenshot's text as it was, not the edits.
    private var hasChanges: Bool { text != originalText }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.body)
                        .frame(minHeight: 160)
                        .accessibilityLabel("Text to send")
                } header: {
                    Text("Text from your screenshot")
                } footer: {
                    Text("Edit it, or remove anything you don't want to send.")
                }

                Section {
                    AIDisclosure()
                }

                Section {
                    Button("Send and analyze") { onFinish(text) }
                        .buttonStyle(.seddlyPrimary)
                        .disabled(isEmpty)
                        .accessibilityIdentifier("aiReview.send")
                    Button("Don't send, use on-device detection") { onFinish(nil) }
                        .buttonStyle(.seddlySecondary)
                        .accessibilityIdentifier("aiReview.keep")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
            .navigationTitle("Before it is sent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") {
                        if hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    } message: {
                        Text("Your edits are lost. You can review the text again later.")
                    }
                }
            }
            .interactiveDismissDisabled(hasChanges)
        }
    }
}

/// What happens to text that is sent to the AI. The same wherever the user
/// decides about it. Keep in line with docs/ARCHITECTURE.md and
/// seddly.com/privacy.
struct AIDisclosure: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.lg) {
            Label(
                "The text goes to Seddly's server, which Supabase hosts, and from there to Anthropic, whose Claude model reads it.",
                systemImage: "arrow.up.forward"
            )
            Label("The screenshot itself is never sent.", systemImage: "photo")
            Label(
                "The text can contain names, phone numbers or anything else that was on the screen.",
                systemImage: "person.text.rectangle"
            )
            Label(
                "Seddly's server doesn't store the text. Anthropic says it deletes it within 30 days, with exceptions for the law and its usage policy.",
                systemImage: "clock"
            )
            Link("Privacy details", destination: AppConfiguration.privacyURL)
                .foregroundStyle(SeddlyColors.accentText)
                .frame(minHeight: SeddlySize.target)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    AITextReviewView(text: "I'll have the AC fixed by next Friday. The repair is free, it's under warranty.") { _ in }
}
