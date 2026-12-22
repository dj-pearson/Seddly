import SwiftUI

/// Adds a commitment from text the user pasted. Who, when and how much are
/// filled in on the device; nothing is sent.
struct ClipboardCommitmentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services

    private let text: String
    private let found: ParsedCommitment?
    @State private var entityName: String
    @State private var summary: String
    @State private var deadline: Date
    @State private var hasDeadline: Bool
    @State private var saveError: String?
    @State private var showingDiscardConfirmation = false

    init(text: String) {
        self.text = text
        let parsed = OnDeviceParser.parse(text, capturedAt: .now)
        found = parsed
        _entityName = State(initialValue: parsed?.counterparty ?? "")
        _summary = State(initialValue: parsed?.summary ?? String(text.prefix(200)))
        _deadline = State(initialValue: parsed?.deadline ?? .now.addingTimeInterval(7 * 86_400))
        _hasDeadline = State(initialValue: parsed?.deadline != nil)
    }

    private var isComplete: Bool {
        ![entityName, summary].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Pasted text") {
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                }
                Section("Commitment details") {
                    TextField("Who made this promise?", text: $entityName)
                    TextField("What did they promise?", text: $summary, axis: .vertical)
                    Toggle("Has a deadline", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("Due by", selection: $deadline, displayedComponents: .date)
                    }
                    if let amount = found?.dollarAmount {
                        LabeledContent("Amount", value: amount.asDollars)
                    }
                }
            }
            .navigationTitle("Add from Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingDiscardConfirmation = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save)
                        .disabled(!isComplete)
                }
            }
            .alert("Couldn't save the commitment", isPresented: Binding(
                read: { saveError != nil }, write: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("\(saveError ?? "") Free up some storage and try again.")
            }
            .confirmationDialog("Discard this text?", isPresented: $showingDiscardConfirmation, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
    }

    private func save() {
        do {
            try services.store.add(
                CommitmentDraft(
                    entityName: entityName,
                    summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
                    fullText: text,
                    deadline: hasDeadline ? deadline : nil,
                    dollarAmount: found?.dollarAmount,
                    source: .manual,
                    type: found?.type,
                    phone: found?.phone
                ),
                in: modelContext
            )
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

#Preview {
    ClipboardCommitmentView(text: "Mike: I'll fix the tap by Friday and refund you $45.").previewServices()
}
