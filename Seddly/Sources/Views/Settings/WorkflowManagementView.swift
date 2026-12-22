import SwiftData
import SwiftUI

/// Own steps for a commitment, next to its status.
struct WorkflowManagementView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomWorkflow.createdAt) private var workflows: [CustomWorkflow]
    @State private var isAdding = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(workflows) { workflow in
                    NavigationLink {
                        WorkflowEditor(workflow: workflow)
                    } label: {
                        WorkflowRow(name: workflow.name, steps: workflow.steps)
                    }
                }
                .onDelete(perform: delete)
            } header: {
                Text("Your workflows")
            } footer: {
                if workflows.isEmpty {
                    Text("A workflow adds your own steps to a commitment. The status stays as it is. Add one below, then choose it on a commitment.")
                }
            }

            Section("Add a template") {
                ForEach(CustomWorkflow.presets, id: \.name) { preset in
                    Button {
                        add(CustomWorkflow(name: preset.name, steps: preset.steps))
                    } label: {
                        WorkflowRow(name: preset.name, steps: preset.steps)
                    }
                    .foregroundStyle(.primary)
                    .disabled(workflows.contains { $0.name == preset.name })
                }
            }
        }
        .navigationTitle("Workflows")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New workflow", systemImage: "plus") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding) {
            NewWorkflowView(onSave: add)
        }
        .alert("Not saved", isPresented: Binding(read: { problem != nil }, write: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func add(_ workflow: CustomWorkflow) {
        modelContext.insert(workflow)
        save()
    }

    private func delete(at offsets: IndexSet) {
        do {
            for workflow in offsets.map({ workflows[$0] }) {
                let id: UUID? = workflow.id
                let users = try modelContext.fetch(
                    FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.workflowID == id })
                )
                for commitment in users {
                    services.store.update(commitment) {
                        $0.workflowID = nil
                        $0.customStatusLabel = nil
                    }
                }
                modelContext.delete(workflow)
            }
        } catch {
            problem = String(localized: "\(error.localizedDescription) Try again.")
            return
        }
        save()
    }

    private func save() {
        do {
            try modelContext.save()
        } catch {
            problem = String(localized: "\(error.localizedDescription) Try again.")
        }
    }
}

private struct WorkflowRow: View {
    let name: String
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
            Text(name)
            Text(steps.formatted(.list(type: .and, width: .narrow)))
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
        }
    }
}

private struct WorkflowEditor: View {
    @Bindable var workflow: CustomWorkflow
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        List {
            Section("Name") {
                TextField("Name", text: $workflow.name)
            }
            StepsSection(steps: $workflow.steps)
        }
        .navigationTitle(workflow.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .onDisappear {
            do {
                try modelContext.save()
            } catch {
                // The screen is gone, so the root view shows it.
                services.store.saveErrorMessage = String(localized: "The workflow wasn't saved: \(error.localizedDescription) Try again.")
            }
        }
    }
}

private struct NewWorkflowView: View {
    let onSave: (CustomWorkflow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var steps: [String] = []

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name)
                }
                StepsSection(steps: $steps)
            }
            .navigationTitle("New workflow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(CustomWorkflow(name: trimmedName, steps: steps))
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty || steps.count < 2)
                }
            }
        }
    }
}

private struct StepsSection: View {
    @Binding var steps: [String]
    @State private var newStep = ""

    private var trimmed: String { newStep.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section {
            ForEach(steps, id: \.self) { Text($0) }
                .onMove { steps.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { steps.remove(atOffsets: $0) }
            HStack {
                TextField("Next step", text: $newStep)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(trimmed.isEmpty || steps.contains(trimmed))
            }
        } header: {
            Text("Steps")
        } footer: {
            Text("At least two, in order. Each name once.")
        }
    }

    private func add() {
        guard !trimmed.isEmpty, !steps.contains(trimmed) else { return }
        steps.append(trimmed)
        newStep = ""
    }
}

#Preview {
    NavigationStack { WorkflowManagementView() }.previewServices()
}
