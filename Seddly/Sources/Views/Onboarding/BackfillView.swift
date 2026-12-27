import SwiftData
import SwiftUI

/// Checks screenshots taken before Seddly was installed.
struct BackfillView: View {
    let onComplete: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(AppServices.self) private var services
    @State private var range = BackfillRange.thirtyDays
    @State private var step = Step.selection
    /// VoiceOver moves to the heading when the check is done.
    @AccessibilityFocusState private var isTitleFocused: Bool

    private enum Step: Equatable {
        case selection
        /// Adding the screenshots to the queue.
        case searching
        case scanning
        case complete(ScreenshotProcessingService.Progress)
        case failed(String)
    }

    private enum BackfillRange: CaseIterable {
        case sevenDays, thirtyDays, ninetyDays, all

        var label: String {
            switch self {
            case .sevenDays: String(localized: "Last 7 days")
            case .thirtyDays: String(localized: "Last 30 days")
            case .ninetyDays: String(localized: "Last 90 days")
            case .all: String(localized: "All screenshots")
            }
        }

        var start: Date? {
            let days: Int
            switch self {
            case .sevenDays: days = 7
            case .thirtyDays: days = 30
            case .ninetyDays: days = 90
            case .all: return nil
            }
            return Calendar.current.date(byAdding: .day, value: -days, to: .now)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SeddlySpacing.xl) {
                Text(title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                content
            }
            .frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(SeddlySpacing.xxl)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: SeddlySpacing.md) { actions }
                .frame(maxWidth: 480)
                .padding(SeddlySpacing.xl)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
    }

    private var title: LocalizedStringKey {
        switch step {
        case .selection: "Check older screenshots"
        case .searching, .scanning: "Checking your screenshots"
        case .complete: "Done"
        case .failed: "The check didn't start"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .selection:
            Text("Which screenshots should Seddly check for promises?")
            VStack(spacing: 0) {
                ForEach(BackfillRange.allCases, id: \.self) { option in
                    ChoiceRow(option.label, isSelected: range == option) { range = option }
                        .frame(minHeight: SeddlySize.target)
                    if option != .all { Divider() }
                }
            }
        case .searching:
            ProgressView("Looking for screenshots…")
        case .scanning:
            scanning
        case .complete(let progress):
            summary(progress)
        case .failed(let message):
            FormMessage(text: message)
        }
    }

    private var scanning: some View {
        let progress = services.processing.progress
        return VStack(alignment: .leading, spacing: SeddlySpacing.md) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .accessibilityLabel("Progress")
            Text("\(progress.done.formatted()) of \(progress.total.formatted())")
                .monospacedDigit()
            Text("\(progress.commitmentsFound) possible commitments found")
            Text("You can continue now. Seddly checks the rest while it is open.")
                .foregroundStyle(SeddlyColors.muted)
        }
    }

    private func summary(_ progress: ScreenshotProcessingService.Progress) -> some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.md) {
            Text("\(progress.done) screenshots checked")
            if progress.commitmentsFound > 0 {
                Text("\(progress.commitmentsFound) possible commitments found")
                    .fontWeight(.semibold)
            } else {
                Text("Nothing was saved. Share a screenshot of a promise to Seddly, or type one in.")
            }
            if progress.failed > 0 {
                Text("\(progress.failed) screenshots couldn't be finished. You find them in the review queue.")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch step {
        case .selection:
            Button("Start") { Task { await start() } }
                .buttonStyle(.seddlyPrimary)
            Button("Skip", action: onComplete)
                .buttonStyle(.seddlySecondary)
        case .searching, .scanning:
            Button("Continue in the app", action: onComplete)
                .buttonStyle(.seddlySecondary)
        case .complete:
            Button("Open your ledger", action: onComplete)
                .buttonStyle(.seddlyPrimary)
        case .failed:
            Button("Try again") { step = .selection }
                .buttonStyle(.seddlyPrimary)
            Button("Skip", action: onComplete)
                .buttonStyle(.seddlySecondary)
        }
    }

    private func start() async {
        step = .searching
        do {
            _ = try await services.processing.enqueueBackfill(since: range.start, in: modelContext)
        } catch {
            step = .failed(error.localizedDescription)
            return
        }
        step = .scanning
        let progress = await services.processQueue()
        step = .complete(progress)
        announce(progress)
    }

    private func announce(_ progress: ScreenshotProcessingService.Progress) {
        var parts = [String(localized: "Done"), String(localized: "\(progress.done) screenshots checked")]
        if progress.commitmentsFound > 0 {
            parts.append(String(localized: "\(progress.commitmentsFound) possible commitments found"))
        }
        if progress.failed > 0 {
            parts.append(String(localized: "\(progress.failed) screenshots couldn't be finished. You find them in the review queue."))
        }
        SeddlyAnnouncement.post(parts.joined(separator: ". "), isImportant: true)
        isTitleFocused = true
    }
}

#Preview {
    BackfillView {}.previewServices()
}
