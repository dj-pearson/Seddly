import SwiftUI
import SwiftData

struct EntityMergeView: View {
    @Environment(AppServices.self) private var services
    @State private var problem: String?
    @Query(sort: \LocalEntity.name) private var entities: [LocalEntity]
    @State private var suggestions: [EntityMergingService.MergeSuggestion] = []
    @State private var hasScanned = false
    @State private var searchText = ""

    private var filteredSuggestions: [EntityMergingService.MergeSuggestion] {
        guard !searchText.isEmpty else { return suggestions }
        return suggestions.filter { suggestion in
            suggestion.primary.name.localizedCaseInsensitiveContains(searchText) ||
            suggestion.duplicates.contains { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var body: some View {
        List {
            if !hasScanned {
                Section {
                    Button {
                        suggestions = EntityMergingService.findMergeCandidates(entities: entities)
                        hasScanned = true
                    } label: {
                        Label("Scan for Duplicates", systemImage: "person.2.circle")
                    }
                }
            } else if suggestions.isEmpty {
                Section {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("No duplicate entities found.")
                    }
                }
            } else if hasScanned && filteredSuggestions.isEmpty && !searchText.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchText)
                }
            } else {
                ForEach(filteredSuggestions) { suggestion in
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Keep: \(suggestion.primary.name)")
                                .fontWeight(.semibold)

                            ForEach(suggestion.duplicates, id: \.id) { dup in
                                HStack {
                                    Image(systemName: "arrow.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("Merge: \(dup.name) (\(dup.totalCommitments) commitments)")
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Text("Similar names, \(suggestion.confidence.formatted(.percent.precision(.fractionLength(0)))) match")
                                .font(.caption)
                                .foregroundStyle(.tertiary)

                            HStack {
                                Button {
                                    merge(suggestion)
                                } label: {
                                    Label("Merge", systemImage: "arrow.triangle.merge")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button {
                                    suggestions.removeAll { $0.id == suggestion.id }
                                } label: {
                                    Text("Skip")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Merge Entities")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search entities")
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
            problem = "\(error.localizedDescription) Nothing was changed. Try again."
        }
    }
}
