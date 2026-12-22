import SwiftUI

struct EscalationLetterView: View {
    let entity: LocalEntity
    @State private var category: CommitmentCategory
    @State private var senderName = ""
    @State private var hasCopied = false

    init(entity: LocalEntity) {
        self.entity = entity
        // Starts with the category most of the items have.
        let counts = Dictionary(grouping: entity.commitments.map(\.category), by: \.self).mapValues(\.count)
        let common = EscalationTemplateService.categories.max { counts[$0, default: 0] < counts[$1, default: 0] }
        _category = State(initialValue: common ?? .housing)
    }

    private var name: String { senderName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var includedCount: Int { EscalationTemplateService.included(from: entity).count }

    private var letter: String {
        EscalationTemplateService.generateLetter(for: entity, category: category, senderName: name)
    }

    var body: some View {
        List {
            if includedCount > 0 {
                Section {
                    Picker("About", selection: $category) {
                        ForEach(EscalationTemplateService.categories) { category in
                            Label(category.label, systemImage: category.icon).tag(category)
                        }
                    }
                    LabeledContent("Your name") {
                        TextField("Required", text: $senderName)
                            .textContentType(.name)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Your name")
                    }
                } footer: {
                    Text("Lists \(includedCount) open or disputed items from \(entity.name).")
                }

                Section {
                    Text(letter)
                        .font(.subheadline)
                        .textSelection(.enabled)
                } header: {
                    Text("Letter")
                } footer: {
                    Text("A template, not legal advice. Check every line before you send it.")
                }

                Section {
                    ShareLink(item: letter) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button(hasCopied ? "Copied" : "Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc", action: copy)
                    if name.isEmpty { FormMessage(text: String(localized: "Enter your name first."), kind: .warning) }
                }
                .disabled(name.isEmpty)
            } else {
                ContentUnavailableView(
                    "Nothing to write about", systemImage: "checkmark.circle",
                    description: Text("\(entity.name) has no open or disputed items.")
                )
            }
        }
        .navigationTitle("Escalation letter")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: letter) { hasCopied = false }
    }

    private func copy() {
        UIPasteboard.general.string = letter
        hasCopied = true
        HapticsService.success()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
    }
}
