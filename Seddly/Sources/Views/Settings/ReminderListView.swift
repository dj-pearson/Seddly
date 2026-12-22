import SwiftData
import SwiftUI
@preconcurrency import UserNotifications

/// Every scheduled reminder, with a way to cancel each one.
struct ReminderListView: View {
    @Query private var commitments: [LocalCommitment]
    @State private var reminders: [Reminder] = []
    @State private var permission: ReminderScheduler.Permission = .notAsked
    @State private var isLoading = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if permission == .denied {
                Section {
                    FormMessage(text: String(localized: "Notifications are off, so reminders don't arrive."), kind: .warning)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            if isLoading {
                ProgressView("Loading…")
            } else if reminders.isEmpty {
                ContentUnavailableView(
                    "No reminders", systemImage: "bell",
                    description: Text("They appear once a commitment has a deadline.")
                )
            } else {
                ForEach(groups, id: \.day) { group in
                    Section {
                        ForEach(group.reminders, content: row)
                    } header: {
                        Text(group.day, format: .dateTime.weekday(.wide).month(.wide).day())
                    }
                }
            }
        }
        .navigationTitle("Scheduled reminders")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private var groups: [(day: Date, reminders: [Reminder])] {
        Dictionary(grouping: reminders) { Calendar.current.startOfDay(for: $0.date) }
            .map { (day: $0.key, reminders: $0.value.sorted { $0.date < $1.date }) }
            .sorted { $0.day < $1.day }
    }

    private func row(_ reminder: Reminder) -> some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
            Text(reminder.title)
                .font(.subheadline.weight(.semibold))
            if let detail = reminder.detail {
                Text(detail)
                    .font(.subheadline)
                    .lineLimit(2)
            }
            Text(reminder.date, style: .time)
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
        }
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .trailing) {
            Button("Cancel reminder", systemImage: "bell.slash", role: .destructive) {
                ReminderScheduler.cancel(reminder.id)
                reminders.removeAll { $0.id == reminder.id }
            }
        }
    }

    private func load() async {
        permission = await ReminderScheduler.permission()
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        reminders = requests.compactMap { Reminder($0, commitments: commitments) }
        isLoading = false
    }
}

extension ReminderListView {
    struct Reminder: Identifiable {
        let id: String
        let title: String
        let detail: String?
        let date: Date

        init?(_ request: UNNotificationRequest, commitments: [LocalCommitment]) {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
                  let date = trigger.nextTriggerDate() else { return nil }
            id = request.identifier
            self.date = date
            // The identifier of a reminder ends with the commitment's id.
            let commitmentID = UUID(uuidString: String(request.identifier.suffix(36)))
            if let commitment = commitments.first(where: { $0.id == commitmentID }) {
                title = commitment.entityName
                detail = commitment.summary
            } else {
                title = request.content.title
                detail = request.content.body.isEmpty ? nil : request.content.body
            }
        }
    }
}

#Preview {
    NavigationStack { ReminderListView() }.previewServices()
}
