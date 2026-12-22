import SwiftUI

struct BackfillView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppServices.self) private var services
    @State private var selectedRange: BackfillRange = .thirtyDays
    @State private var step: Step = .selection

    private enum Step: Equatable {
        case selection
        /// Adding the screenshots to the queue.
        case searching
        case scanning
        case complete(ScreenshotProcessingService.Progress)
        case failed(String)
    }

    var onComplete: () -> Void

    enum BackfillRange: String, CaseIterable {
        case sevenDays = "Last 7 days"
        case thirtyDays = "Last 30 days"
        case ninetyDays = "Last 90 days"
        case allTime = "All screenshots"

        var date: Date? {
            switch self {
            case .sevenDays: Calendar.current.date(byAdding: .day, value: -7, to: .now)
            case .thirtyDays: Calendar.current.date(byAdding: .day, value: -30, to: .now)
            case .ninetyDays: Calendar.current.date(byAdding: .day, value: -90, to: .now)
            case .allTime: nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            switch step {
            case .selection: selectionView
            case .searching: ProgressView("Looking for screenshots…")
            case .scanning: scanningView
            case .complete(let progress): completeView(progress)
            case .failed(let message): failedView(message)
            }

            Spacer()
        }
        .padding()
    }

    private var selectionView: some View {
        VStack(spacing: 24) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 60))
                .foregroundStyle(SeddlyColors.accentText)

            Text("Scan Existing Screenshots")
                .font(.title2)
                .fontWeight(.bold)

            Text("Want to check your existing screenshots for commitments people have already made?")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(BackfillRange.allCases, id: \.self) { range in
                    Button {
                        selectedRange = range
                    } label: {
                        HStack {
                            Text(range.rawValue)
                            Spacer()
                            if selectedRange == range {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(SeddlyColors.accentText)
                            }
                        }
                        .padding()
                        .background(selectedRange == range ? Color.accentColor.opacity(0.1) : Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                startBackfill()
            } label: {
                Text("Start Scanning")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Skip") {
                onComplete()
            }
            .foregroundStyle(.secondary)
        }
    }

    private var scanningView: some View {
        let progress = services.processing.progress
        return VStack(spacing: 20) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))

            Text("Scanning \(progress.done) of \(progress.total)")
                .font(.title3)
                .fontWeight(.semibold)

            Text("\(progress.commitmentsFound) possible commitment\(progress.commitmentsFound == 1 ? "" : "s") found")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button("Continue Later") { onComplete() }
                .foregroundStyle(.secondary)
        }
    }

    private func completeView(_ progress: ScreenshotProcessingService.Progress) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .foregroundStyle(.green)

            Text("Scan Complete")
                .font(.title2)
                .fontWeight(.bold)

            VStack(spacing: 8) {
                Text("\(progress.done) screenshot\(progress.done == 1 ? "" : "s") scanned")
                    .foregroundStyle(.secondary)

                if progress.commitmentsFound > 0 {
                    Text("\(progress.commitmentsFound) possible commitment\(progress.commitmentsFound == 1 ? "" : "s") found")
                        .fontWeight(.semibold)
                        .foregroundStyle(SeddlyColors.accentText)
                } else {
                    Text("No commitments saved yet. Add one yourself, or share a screenshot of a promise to Seddly.")
                        .foregroundStyle(.secondary)
                }
                if progress.failed > 0 {
                    Text("\(progress.failed) couldn't be finished. Find them in the review queue.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .multilineTextAlignment(.center)

            Button {
                onComplete()
            } label: {
                Text("View Ledger")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 60))
                .foregroundStyle(.orange)
            Text(message)
                .multilineTextAlignment(.center)
            Button("Try Again") { step = .selection }
                .buttonStyle(.borderedProminent)
            Button("Skip") { onComplete() }
                .foregroundStyle(.secondary)
        }
    }

    private func startBackfill() {
        step = .searching
        Task {
            do {
                _ = try await services.processing.enqueueBackfill(since: selectedRange.date, in: modelContext)
            } catch {
                step = .failed("The scan couldn't start: \(error.localizedDescription)")
                return
            }
            step = .scanning
            let progress = await services.processQueue()
            if progress.commitmentsFound > 0 {
                AppGroupDefaults.store.set(true, forKey: "showBackfillReviewBanner")
            }
            step = .complete(progress)
        }
    }
}

#Preview {
    BackfillView {}.previewServices()
}
