import PhotosUI
import SwiftData
import SwiftUI

/// Adds a commitment, or edits one.
struct ManualEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppServices.self) private var services
    @Query(sort: \LocalEntity.name) private var people: [LocalEntity]
    @State private var viewModel: ManualEntryViewModel
    @State private var isChoosingTemplate = false
    @State private var hasAttemptedSave = false
    @State private var saveError: String?
    @State private var isConfirmingDiscard = false
    /// Explains reminders before the system asks, for people who skipped
    /// onboarding.
    @State private var isExplainingReminders = false

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var attachedImage: UIImage?
    @State private var photoProblem: PhotoProblem?

    private enum PhotoProblem { case noAccess, notLoaded }

    init(editing commitment: LocalCommitment? = nil) {
        _viewModel = State(initialValue: ManualEntryViewModel(editing: commitment))
    }

    private var isEditing: Bool { viewModel.original != nil }

    /// Known names to choose from, until one is written in full.
    private var suggestions: [LocalEntity] {
        let typed = viewModel.entityName.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, !people.contains(where: { $0.name == typed }) else { return [] }
        return Array(people.filter { $0.name.localizedStandardContains(typed) }.prefix(4))
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isEditing { shortcutSection }
                nameSection
                promiseSection
                deadlineSection
                amountSection
                Section {
                    Picker("Category", selection: $viewModel.category) {
                        ForEach(CommitmentCategory.allCases) { category in
                            Label(category.label, systemImage: category.icon).tag(category)
                        }
                    }
                }
                screenshotSection
                Section("Notes") {
                    TextField("Optional", text: $viewModel.notes, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityLabel("Notes")
                }
            }
            .navigationTitle(isEditing ? "Edit commitment" : "Add commitment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if viewModel.hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("entry.save")
                }
            }
            // Swiping the sheet down would lose what was typed.
            .interactiveDismissDisabled(viewModel.hasChanges)
            .onChange(of: pickedPhoto) { _, item in
                if let item { Task { await attach(item) } }
            }
            .alert("Not saved", isPresented: Binding(
                read: { saveError != nil }, write: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .alert("Get reminders before deadlines?", isPresented: $isExplainingReminders) {
                Button("Continue") {
                    Task {
                        await services.prepareReminders()
                        dismiss()
                    }
                }
                Button("Not now", role: .cancel) { dismiss() }
            } message: {
                Text("Seddly reminds you the day before a deadline. iOS asks next whether to allow notifications.")
            }
            .sheet(isPresented: $isChoosingTemplate) {
                TemplatePickerView { template in
                    viewModel.use(template)
                    isChoosingTemplate = false
                }
            }
        }
    }

    // MARK: - Sections

    private var shortcutSection: some View {
        Section {
            // The system button, so that reading the clipboard never asks.
            LabeledContent("Fill in from a copied message") {
                PasteButton(payloadType: String.self) { texts in
                    Task { @MainActor in viewModel.fill(from: texts.joined(separator: "\n")) }
                }
                .labelStyle(.titleOnly)
            }
            Button("Use a template") { isChoosingTemplate = true }
        } footer: {
            Text("The message is read on this device.")
        }
    }

    private var nameSection: some View {
        Section("Who made the promise?") {
            TextField("Person or company", text: $viewModel.entityName)
                .textContentType(.organizationName)
                .accessibilityIdentifier("entry.name")
            ForEach(suggestions) { person in
                Button {
                    viewModel.entityName = person.name
                } label: {
                    HStack {
                        Text(person.name)
                        Spacer()
                        Text("\(person.totalCommitments) items")
                            .foregroundStyle(SeddlyColors.muted)
                    }
                }
                .foregroundStyle(.primary)
            }
            if hasAttemptedSave, let error = viewModel.entityNameError { FormMessage(text: error) }
        }
    }

    private var promiseSection: some View {
        Section("What was promised?") {
            TextField("Describe the promise", text: $viewModel.summary, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("entry.summary")
            if hasAttemptedSave || viewModel.summary.count > ManualEntryViewModel.summaryMaxLength,
               let error = viewModel.summaryError {
                FormMessage(text: error)
            }
        }
    }

    private var deadlineSection: some View {
        Section {
            Toggle("Has a deadline", isOn: $viewModel.hasDeadline)
                .accessibilityIdentifier("entry.hasDeadline")
            if viewModel.hasDeadline {
                DatePicker("Due by", selection: $viewModel.shownDeadline, displayedComponents: .date)
                if DeadlineRules.daysUntil(viewModel.shownDeadline) < 0 {
                    FormMessage(text: String(localized: "This day has passed, so it will show as overdue."), kind: .warning)
                }
            }
        }
    }

    private var amountSection: some View {
        Section {
            LabeledContent("Amount in US dollars") {
                TextField("Optional", text: $viewModel.dollarAmount)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Amount in US dollars")
                    .accessibilityIdentifier("entry.amount")
            }
            if hasAttemptedSave, let error = viewModel.dollarAmountError { FormMessage(text: error) }
        }
    }

    private var screenshotSection: some View {
        Section {
            if viewModel.screenshotAssetID != nil {
                if let attachedImage {
                    Image(uiImage: attachedImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.small))
                        .accessibilityLabel("Attached screenshot")
                } else {
                    Label("Screenshot attached", systemImage: "photo")
                }
                Button("Remove screenshot", role: .destructive) {
                    viewModel.screenshotAssetID = nil
                    attachedImage = nil
                    pickedPhoto = nil
                }
            } else {
                // The library is needed for an identifier the app can keep.
                PhotosPicker(selection: $pickedPhoto, matching: .screenshots, photoLibrary: .shared()) {
                    Label("Attach a screenshot", systemImage: "photo")
                }
            }
            switch photoProblem {
            case .noAccess:
                FormMessage(text: String(
                    localized: "Not attached. Seddly keeps a link to the photo, which needs access to your photo library."
                ))
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            case .notLoaded:
                FormMessage(text: String(
                    localized: "The screenshot couldn't be loaded. Check your connection if it is in iCloud, then choose it again."
                ))
            case nil: EmptyView()
            }
        }
    }

    // MARK: - Actions

    private func attach(_ item: PhotosPickerItem) async {
        photoProblem = nil
        defer { pickedPhoto = nil }
        // Choosing a photo needs no permission, but showing it again later does.
        var access = PhotoLibraryService.access()
        if access == .notAsked { access = await PhotoLibraryService.requestAccess() }
        guard access.canRead, let id = item.itemIdentifier,
              await PhotoLibraryService.existing(among: [id]).contains(id) else {
            photoProblem = .noAccess
            return
        }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            photoProblem = .notLoaded
            return
        }
        attachedImage = image
        viewModel.screenshotAssetID = id
    }

    private func save() {
        hasAttemptedSave = true
        guard viewModel.isValid else {
            let problems = [viewModel.entityNameError, viewModel.summaryError, viewModel.dollarAmountError]
            UIAccessibility.post(
                notification: .announcement, argument: problems.compactMap(\.self).joined(separator: " ")
            )
            return
        }
        do {
            try viewModel.save(in: modelContext, store: services.store)
        } catch let error as PlanLimit.Reached {
            saveError = error.localizedDescription
            return
        } catch {
            saveError = String(localized: "\(error.localizedDescription) Free up some storage and try again.")
            return
        }
        // The first deadline is the moment when reminders become useful.
        guard viewModel.hasDeadline else { return dismiss() }
        Task {
            if await ReminderScheduler.permission() == .notAsked, !LaunchArguments.isUITesting {
                isExplainingReminders = true
            } else {
                await services.prepareReminders()
                dismiss()
            }
        }
    }
}

private struct TemplatePickerView: View {
    let onSelect: (CommitmentTemplate) -> Void
    @Environment(\.dismiss) private var dismiss

    private var groups: [(category: CommitmentCategory, templates: [CommitmentTemplate])] {
        CommitmentCategory.allCases.compactMap { category in
            let templates = CommitmentTemplate.allTemplates.filter { $0.category == category }
            return templates.isEmpty ? nil : (category, templates)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups, id: \.category) { group in
                    Section(group.category.label) {
                        ForEach(group.templates) { template in
                            Button {
                                onSelect(template)
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
                                        Text(template.name)
                                        Text(template.defaultSummary)
                                            .font(.footnote)
                                            .foregroundStyle(SeddlyColors.muted)
                                        if let days = template.suggestedDeadlineDays {
                                            Text("Due in \(days) days")
                                                .font(.footnote)
                                                .foregroundStyle(SeddlyColors.muted)
                                        }
                                    }
                                } icon: {
                                    Image(systemName: template.icon)
                                        .foregroundStyle(SeddlyColors.accentText)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    ManualEntryView().previewServices()
}
