import SwiftUI

/// Runs the on-device detection on a few recent screenshots, so the user sees
/// what it does. Saves and sends nothing.
struct AICoachView: View {
    let onComplete: () -> Void
    @State private var step = Step.intro
    @State private var results: [CoachResult] = []
    /// VoiceOver moves to the heading when the result is ready.
    @AccessibilityFocusState private var isTitleFocused: Bool

    private enum Step { case intro, reading, done }

    private struct CoachResult: Identifiable {
        let id = UUID()
        let image: UIImage
        let promise: String?
        let explanation: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SeddlySpacing.xl) {
                Text(step == .done ? "What Seddly found" : "Try it on your screenshots")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                switch step {
                case .intro:
                    Text("Seddly checks up to three recent screenshots on this device and shows you the result. Nothing is saved or sent.")
                case .reading:
                    ProgressView("Reading your screenshots…")
                case .done:
                    if results.isEmpty {
                        Text("There are no screenshots from the last 30 days on this device.")
                    } else {
                        Text("This was only an example. Next, you can choose which screenshots to check and save.")
                    }
                }
                ForEach(results, content: card)
            }
            .frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(SeddlySpacing.xxl)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: SeddlySpacing.md) {
                if step == .intro {
                    Button("Show me") {
                        SeddlyAnnouncement.post(String(localized: "Reading your screenshots…"))
                        Task { await read() }
                    }
                        .buttonStyle(.seddlyPrimary)
                    Button("Skip", action: onComplete)
                        .buttonStyle(.seddlySecondary)
                } else {
                    Button("Continue", action: onComplete)
                        .buttonStyle(.seddlyPrimary)
                        .disabled(step == .reading)
                }
            }
            .frame(maxWidth: 480)
            .padding(SeddlySpacing.xl)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private func card(_ result: CoachResult) -> some View {
        HStack(alignment: .top, spacing: SeddlySpacing.lg) {
            Image(uiImage: result.image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.small))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
                Label(
                    result.promise == nil ? "No promise found" : "Possible promise",
                    systemImage: result.promise == nil ? "minus.circle" : "checkmark.circle"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(result.promise == nil ? SeddlyColors.muted : SeddlyColors.fulfilled)
                if let promise = result.promise { Text(promise) }
                Text(result.explanation)
                    .font(.footnote)
                    .foregroundStyle(SeddlyColors.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func read() async {
        step = .reading
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: .now)
        for item in await PhotoLibraryService.screenshots(since: cutoff).suffix(3).reversed() {
            // Screenshots that are only in iCloud are skipped here.
            guard let image = try? await PhotoLibraryService.image(for: item.id, allowsDownload: false),
                  let text = try? await TextRecognizer.text(in: image) else { continue }
            results.append(Self.result(image: image, text: text, capturedAt: item.createdAt))
        }
        step = .done
        let found = results.filter { $0.promise != nil }.count
        SeddlyAnnouncement.post(results.isEmpty
            ? String(localized: "There are no screenshots from the last 30 days on this device.")
            : String(localized: "\(found) possible commitments found"), isImportant: true)
        isTitleFocused = true
    }

    /// The same rules as the real scan.
    private static func result(image: UIImage, text: String, capturedAt: Date) -> CoachResult {
        guard !text.isEmpty else {
            return CoachResult(image: image, promise: nil, explanation: String(localized: "It has no readable text."))
        }
        let canHoldPromise = ClassifierService.classify(text: text).shouldProcess
        guard canHoldPromise, let found = OnDeviceParser.parse(text, capturedAt: capturedAt) else {
            return CoachResult(
                image: image, promise: nil, explanation: String(localized: "Nothing in the text reads like a promise.")
            )
        }
        return CoachResult(image: image, promise: found.summary, explanation: found.explanation)
    }
}

#Preview {
    AICoachView {}.previewServices()
}
