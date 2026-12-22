import SwiftData
import SwiftUI

struct EntityMergeView: View {
    @Environment(AppServices.self) private var services
    @Query(sort: \LocalEntity.name) private var entities: [LocalEntity]
    @State private var suggestions: [EntityMergingService.MergeSuggestion] = []
    @State private var merging: EntityMergingService.MergeSuggestion?
    @State private var problem: String?

    var body: some View {
        List {
            if suggestions.isEmpty {
                ContentUnavailableView(
                    "No similar names", systemImage: "person.2",
                    description: Text("If the same person or company is saved under two names, you can merge them here.")
                )
            }
            ForEach(suggestions) { suggestion in
                Section {
                    LabeledContent("Keep", value: suggestion.primary.name)
                    ForEach(suggestion.duplicates) { duplicate in
                        LabeledContent("Merge into it") {
                            VStack(alignment: .trailing) {
                                Text(duplicate.name)
                                Text("\(duplicate.totalCommitments) commitments")
                                    .font(.footnote)
                            }
                        }
                    }
                    Button("Merge…") { merging = suggestion }
                    Button("Keep separate") { suggestions.removeAll { $0.id == suggestion.id } }
                }
            }
        }
        .navigationTitle("Merge names")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { suggestions = EntityMergingService.findMergeCandidates(entities: entities) }
        .confirmationDialog(
            "Merge these names?",
            isPresented: Binding(read: { merging != nil }, write: { if !$0 { merging = nil } }),
            titleVisibility: .visible, presenting: merging
        ) { suggestion in
            Button("Merge") { merge(suggestion) }
            Button("Cancel", role: .cancel) {}
        } message: { suggestion in
            Text("All their commitments move to \(suggestion.primary.name). This can't be undone.")
        }
        .alert("Not merged", isPresented: Binding(read: { problem != nil }, write: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func merge(_ suggestion: EntityMergingService.MergeSuggestion) {
        // Merging deletes the duplicates, so the id has to be read first.
        let id = suggestion.id
        do {
            try services.store.mergeEntities(suggestion.duplicates, into: suggestion.primary)
            suggestions.removeAll { $0.id == id }
            HapticsService.success()
        } catch {
            problem = String(localized: "\(error.localizedDescription) Nothing was changed. Try again.")
        }
    }
}

#Preview {
    NavigationStack { EntityMergeView() }.previewServices()
}
