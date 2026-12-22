import SwiftData
import SwiftUI

struct CommitmentDetailView: View {
    let commitment: LocalCommitment
    @Environment(AppServices.self) private var services
    @Environment(CalendarService.self) private var calendar
    @Environment(LedgerFlow.self) private var flow: LedgerFlow?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query(sort: \CustomWorkflow.createdAt) private var workflows: [CustomWorkflow]
    @State private var sheet: Sheet?
    @State private var problem: Problem?
    @State private var confirmation: String?
    @State private var isConfirmingDelete = false

    private enum Sheet: String, Identifiable {
        case edit, snooze, reminder
        var id: String { rawValue }
    }

    private struct Problem {
        let message: String
        /// The fix is a permission in the Settings app.
        var needsSettings = false
    }

    private var status: CommitmentStatus { commitment.isOverdue ? .overdue : commitment.status }

    var body: some View {
        // A deleted item can be drawn once more while the screen closes.
        if commitment.modelContext == nil {
            ContentUnavailableView("This commitment was deleted", systemImage: "trash")
        } else {
            alerts(list)
        }
    }

    private var list: some View {
        List {
            overviewSection
            statusSection
            NotesSection(commitment: commitment)
            originSections
            RelatedSection(commitment: commitment)
            shareSection
            planSection
            Section {
                Button("Delete commitment", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    .foregroundStyle(SeddlyColors.overdue)
            }
        }
        .navigationTitle("Commitment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { sheet = .edit }
                    .accessibilityIdentifier("detail.edit")
            }
        }
        .sheet(item: $sheet, onDismiss: updateCalendarEvent) { sheet in
            switch sheet {
            case .edit:
                ManualEntryView(editing: commitment)
            case .snooze:
                DatePickerSheet(
                    title: "Snooze", label: "Snooze until",
                    note: "Hides it from the ledger until then. The deadline and its reminders stay as they are.",
                    action: "Snooze"
                ) { services.store.snooze(commitment, until: $0) }
            case .reminder:
                DatePickerSheet(
                    title: "Reminder", label: "Remind me on",
                    note: "Replaces a reminder you set for this commitment before.", action: "Set"
                ) { date in Task { await setReminder(at: date) } }
            }
        }
    }

    private func alerts(_ view: some View) -> some View {
        view
            .alert("Delete this commitment?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone. To keep the record, dismiss it instead.")
            }
            .alert("Something went wrong", isPresented: Binding(
                read: { problem != nil }, write: { if !$0 { problem = nil } }
            ), presenting: problem) { problem in
                if problem.needsSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem.message)
            }
    }

    // MARK: - What was promised

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                TagView(status: status, customLabel: commitment.customStatusLabel)
                Text(commitment.summary)
                    .font(.title3.weight(.semibold))
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                Text(DeadlineText.text(for: commitment.deadline, status: commitment.status))
                    .font(.subheadline)
                    .fontWeight(commitment.isOverdue ? .semibold : nil)
                    .foregroundStyle(commitment.isOverdue ? SeddlyColors.overdue : SeddlyColors.muted)
            }
            .padding(.vertical, SeddlySpacing.xs)

            if let entity = commitment.person {
                NavigationLink(value: LedgerRoute.person(entity)) {
                    LabeledContent("From", value: commitment.entityName)
                }
            } else {
                LabeledContent("From", value: commitment.entityName)
            }
            if let deadline = commitment.deadline {
                LabeledContent("Deadline", value: deadline, format: .dateTime.weekday(.wide).month(.wide).day().year())
            }
            if let amount = commitment.dollarAmount {
                LabeledContent("Amount", value: amount.asDollars)
            }
            if commitment.isSnoozed, let until = commitment.snoozedUntil {
                LabeledContent {
                    Button("Wake") { services.store.snooze(commitment, until: nil) }
                        .foregroundStyle(SeddlyColors.accentText)
                } label: {
                    Label {
                        Text("Snoozed until \(until.formatted(date: .abbreviated, time: .shortened))")
                    } icon: {
                        Image(systemName: "moon.zzz")
                    }
                }
            }
        }
    }

    private var statusSection: some View {
        Section {
            Picker("Status", selection: Binding(
                // "Overdue" follows from the deadline, so it isn't a choice.
                read: { commitment.status == .overdue ? .pending : commitment.status }, write: setStatus
            )) {
                ForEach(CommitmentStatus.choices) { status in
                    Text(status == .pending && commitment.isOverdue ? CommitmentStatus.overdue.label : status.label)
                        .tag(status)
                }
            }
            .accessibilityIdentifier("detail.status")

            Picker("Category", selection: Binding(
                read: { commitment.category },
                write: { category in services.store.update(commitment) { $0.category = category } }
            )) {
                ForEach(CommitmentCategory.allCases) { category in
                    Label(category.label, systemImage: category.icon).tag(category)
                }
            }

            if !workflows.isEmpty { workflowPickers }
        }
    }

    @ViewBuilder
    private var workflowPickers: some View {
        Picker("Workflow", selection: Binding(
            read: { commitment.workflowID },
            write: { id in
                let first = workflows.first { $0.id == id }?.steps.first
                services.store.update(commitment) {
                    $0.workflowID = id
                    $0.customStatusLabel = first
                }
            }
        )) {
            Text("None").tag(UUID?.none)
            ForEach(workflows) { Text($0.name).tag(Optional($0.id)) }
        }
        if let workflow = workflows.first(where: { $0.id == commitment.workflowID }) {
            Picker("Step", selection: Binding(
                read: { commitment.customStatusLabel ?? workflow.steps.first ?? "" },
                write: { step in services.store.update(commitment) { $0.customStatusLabel = step } }
            )) {
                ForEach(workflow.steps, id: \.self) { Text($0).tag($0) }
            }
        }
    }

    // MARK: - Where it comes from

    @ViewBuilder
    private var originSections: some View {
        if let assetID = commitment.screenshotAssetID, !assetID.hasPrefix(AppConstants.sharedItemPrefix) {
            ScreenshotSection(assetID: assetID)
        }

        Section("Source") {
            LabeledContent("How it was added", value: commitment.source.label)
            if commitment.source != .manual, let date = commitment.screenshotDate {
                LabeledContent("Screenshot taken", value: date, format: .dateTime.month(.wide).day().year())
            }
            LabeledContent("Saved in Seddly", value: commitment.createdAt, format: .dateTime.month(.wide).day().year())
            if let reasoning = commitment.aiReasoning {
                VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                    ConfidenceBadgeView(score: commitment.confidenceScore)
                    Text(reasoning)
                        .font(.subheadline)
                        .foregroundStyle(SeddlyColors.muted)
                }
            }
        }

        if !commitment.fullText.isEmpty, commitment.fullText != commitment.summary {
            Section("Original text") {
                Text(commitment.fullText)
                    .font(.subheadline)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: - What can be done

    private var shareSection: some View {
        Section("Share") {
            ShareLink(item: CommitmentSharingService.generateReminderMessage(for: commitment)) {
                Label("Send a reminder message", systemImage: "paperplane")
            }
            ShareLink(item: CommitmentSharingService.generateEvidenceSummary(for: commitment)) {
                Label("Share the record", systemImage: "square.and.arrow.up")
            }
        }
    }

    private var planSection: some View {
        Section("Plan") {
            Button("Set a reminder", systemImage: "bell.badge") { sheet = .reminder }
            if let confirmation {
                Label(confirmation, systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(SeddlyColors.fulfilled)
            }
            if !commitment.isSnoozed {
                Button("Snooze", systemImage: "moon.zzz") { sheet = .snooze }
            }
            if let eventID = commitment.calendarEventID {
                Button("Remove from calendar", systemImage: "calendar.badge.minus") { removeFromCalendar(eventID) }
            } else if commitment.deadline != nil {
                Button("Add to calendar", systemImage: "calendar.badge.plus") { Task { await addToCalendar() } }
            }
        }
    }

    // MARK: - Actions

    private func setStatus(_ status: CommitmentStatus) {
        services.store.setStatus(status, for: commitment)
        HapticsService.tap()
        if status.isFinished, let eventID = commitment.calendarEventID {
            removeFromCalendar(eventID)
        } else {
            updateCalendarEvent()
        }
    }

    private func delete() {
        let eventID = commitment.calendarEventID
        do {
            try services.store.delete([commitment], in: modelContext)
        } catch {
            problem = Problem(message: String(localized: "It wasn't deleted: \(error.localizedDescription) Try again."))
            return
        }
        flow?.close(.commitment(commitment))
        guard let eventID else { return }
        do {
            try calendar.removeEvent(identifier: eventID)
        } catch {
            services.store.saveErrorMessage = String(
                localized: "The commitment was deleted, but its calendar event wasn't. Remove it in the Calendar app."
            )
        }
    }

    private func addToCalendar() async {
        if !calendar.isAuthorized, await !calendar.requestAccess() {
            problem = Problem(message: CalendarService.CalendarError.noAccess.localizedDescription, needsSettings: true)
            return
        }
        attempt {
            let eventID = try calendar.createEvent(for: commitment)
            // The event exists only on this device, so nothing is synced.
            commitment.calendarEventID = eventID
            try modelContext.save()
            HapticsService.success()
        }
    }

    private func removeFromCalendar(_ eventID: String) {
        attempt {
            try calendar.removeEvent(identifier: eventID)
            commitment.calendarEventID = nil
            try modelContext.save()
        }
    }

    private func updateCalendarEvent() {
        guard let eventID = commitment.calendarEventID else { return }
        // Without a deadline there is no day for the event to be on.
        guard commitment.deadline != nil else {
            removeFromCalendar(eventID)
            return
        }
        attempt { try calendar.updateEvent(identifier: eventID, commitment: commitment) }
    }

    private func attempt(_ calendarChange: () throws -> Void) {
        do {
            try calendarChange()
        } catch {
            problem = Problem(message: String(localized: "Your calendar wasn't changed: \(error.localizedDescription)"))
        }
    }

    private func setReminder(at date: Date) async {
        guard await ReminderScheduler.requestPermissionIfNeeded() else {
            problem = Problem(
                message: String(localized: "Seddly may not send notifications. Allow them in Settings, then set the reminder again."),
                needsSettings: true
            )
            return
        }
        do {
            try await ReminderScheduler.scheduleCustom(
                for: commitment.id, title: commitment.entityName, body: commitment.summary, at: date
            )
        } catch {
            problem = Problem(message: String(localized: "The reminder wasn't set: \(error.localizedDescription) Try again."))
            return
        }
        let day = date.formatted(date: .abbreviated, time: .shortened)
        let message = String(localized: "Reminder set for \(day)")
        confirmation = message
        UIAccessibility.post(notification: .announcement, argument: message)
        HapticsService.success()
    }
}

// MARK: - Sections with their own state

private struct NotesSection: View {
    let commitment: LocalCommitment
    @Environment(AppServices.self) private var services
    @FocusState private var isEditing: Bool
    @State private var text: String

    init(commitment: LocalCommitment) {
        self.commitment = commitment
        _text = State(initialValue: commitment.notes ?? "")
    }

    var body: some View {
        Section("Notes") {
            TextField("Add a note", text: $text, axis: .vertical)
                .lineLimit(2...8)
                .focused($isEditing)
                .accessibilityLabel("Notes")
                .onChange(of: isEditing) { _, isEditing in
                    if !isEditing { save() }
                }
                .onChange(of: commitment.notes) { _, notes in
                    // Changed in the form, or on another device.
                    if !isEditing { text = notes ?? "" }
                }
        }
        // Leaving the screen keeps what was typed.
        .onDisappear(perform: save)
    }

    private func save() {
        let notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard commitment.modelContext != nil, notes != commitment.notes ?? "" else { return }
        services.store.update(commitment) { $0.notes = notes.isEmpty ? nil : notes }
    }
}

private struct ScreenshotSection: View {
    let assetID: String
    @State private var image: UIImage?
    @State private var hasFailed = false
    @State private var attempts = 0

    var body: some View {
        Section("Screenshot") {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.small))
                    .accessibilityLabel("Screenshot of the original message")
            } else if hasFailed {
                Text("The screenshot couldn't be loaded. It may have been deleted, or Seddly may have no access to it.")
                    .font(.subheadline)
                    .foregroundStyle(SeddlyColors.muted)
                Button("Try again") { attempts += 1 }
            } else {
                ProgressView("Loading…")
            }
        }
        .task(id: attempts) {
            hasFailed = false
            do {
                image = try await PhotoLibraryService.image(for: assetID, allowsDownload: true)
            } catch {
                hasFailed = !Task.isCancelled
            }
        }
    }
}

/// More from the same person.
private struct RelatedSection: View {
    let commitment: LocalCommitment
    @Environment(SubscriptionService.self) private var subscription

    var body: some View {
        if let entity = commitment.person {
            let related = LedgerViewModel.shownHistory(entity.commitments, tier: subscription.currentTier)
                .filter { $0.id != commitment.id }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(5)
            if !related.isEmpty {
                Section("Also from \(entity.name)") {
                    ForEach(related) { other in
                        NavigationLink(value: LedgerRoute.commitment(other)) {
                            CommitmentTimelineRow(commitment: other)
                        }
                        .accessibilityIdentifier("detail.related")
                    }
                }
            }
        }
    }
}

/// Promise, date and status, for lists about one person.
struct CommitmentTimelineRow: View {
    let commitment: LocalCommitment

    var body: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
            Text(commitment.createdAt, format: .dateTime.month(.abbreviated).day().year())
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
            Text(commitment.summary)
                .font(.subheadline)
            TagView(
                status: commitment.isOverdue ? .overdue : commitment.status, customLabel: commitment.customStatusLabel
            )
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DatePickerSheet: View {
    let title: LocalizedStringKey
    let label: LocalizedStringKey
    let note: LocalizedStringKey
    let action: LocalizedStringKey
    let onChoose: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(label, selection: $date, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text(note)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) {
                        onChoose(date)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
