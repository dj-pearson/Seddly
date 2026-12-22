import SwiftUI

struct AICoachView: View {
    var onComplete: () -> Void

    @State private var currentStep = 0
    @State private var total = 0
    @State private var processedResults: [CoachResult] = []
    @State private var isProcessing = false
    @State private var isTextRead = false
    @State private var currentImage: UIImage?
    @ScaledMetric(relativeTo: .title) private var largeIconSize: CGFloat = 60
    @ScaledMetric(relativeTo: .title) private var mediumIconSize: CGFloat = 50
    @ScaledMetric(relativeTo: .body) private var topSpacing: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var sectionSpacing: CGFloat = 20

    struct CoachResult: Identifiable {
        let id = UUID()
        let image: UIImage
        let ocrText: String
        let ruleScore: Int
        let classification: String
        let commitmentFound: Bool
        let explanation: String
    }

    var body: some View {
        VStack(spacing: 0) {
            // Progress bar
            ProgressView(value: Double(currentStep), total: 4)
                .padding(.horizontal)
                .padding(.top)

            ScrollView {
                VStack(spacing: 24) {
                    switch currentStep {
                    case 0: introStep
                    case 1: processingStep
                    case 2: resultsStep
                    case 3: completeStep
                    default: EmptyView()
                    }
                }
                .padding()
            }
        }
    }

    // MARK: - Steps

    private var introStep: some View {
        VStack(spacing: 24) {
            Spacer().frame(height: topSpacing)

            Image(systemName: "sparkles")
                .font(.system(size: largeIconSize))
                .foregroundStyle(SeddlyColors.accentText)

            Text("See How Seddly Works")
                .font(.title2.bold())

            Text("We'll grab a few of your recent screenshots and show you exactly how Seddly analyzes them — step by step.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                CoachBullet(number: 1, text: "We read the text from your screenshot (on-device)")
                CoachBullet(number: 2, text: "We classify what type of screenshot it is")
                CoachBullet(number: 3, text: "We scan for commitment language (promises, deadlines, amounts)")
                CoachBullet(number: 4, text: "You see exactly what we found and why")
            }
            .padding()
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
                startProcessing()
            } label: {
                Text("Let's Go")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Skip") { onComplete() }
                .foregroundStyle(.secondary)
        }
    }

    private var processingStep: some View {
        VStack(spacing: 24) {
            Spacer().frame(height: sectionSpacing)

            if let image = currentImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 4)
            }

            if isProcessing {
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.3)
                    Text("Analyzing screenshot \(processedResults.count + 1) of \(total)...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 8) {
                        CoachStatusRow(icon: "text.viewfinder", label: "Reading text", done: isTextRead)
                        CoachStatusRow(icon: "tag", label: "Classifying screenshot type", done: isTextRead)
                        CoachStatusRow(icon: "magnifyingglass", label: "Scanning for commitments", done: false)
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }

            // Show results as they come in
            ForEach(processedResults) { result in
                CoachResultCard(result: result)
            }
        }
    }

    private var resultsStep: some View {
        VStack(spacing: 24) {
            Spacer().frame(height: sectionSpacing)

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: mediumIconSize))
                .foregroundStyle(.green)

            Text("Analysis Complete")
                .font(.title2.bold())

            let found = processedResults.filter(\.commitmentFound).count
            if found > 0 {
                Text("Seddly found \(found) potential commitment\(found == 1 ? "" : "s") in your screenshots!")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            } else {
                Text("No commitments detected in these screenshots — that's normal! Seddly works best with text conversations, emails, and receipts.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            ForEach(processedResults) { result in
                CoachResultCard(result: result)
            }

            Text("This was a demonstration on your device. Nothing was saved or sent. Next, choose which screenshots to scan.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)

            Button {
                currentStep = 3
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var completeStep: some View {
        VStack(spacing: 24) {
            Spacer().frame(height: topSpacing)

            Image(systemName: "hand.thumbsup.fill")
                .font(.system(size: largeIconSize))
                .foregroundStyle(SeddlyColors.accentText)

            Text("You're All Set")
                .font(.title2.bold())

            Text("Next you can scan older screenshots. You can always add commitments yourself, edit anything Seddly finds, and change the settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(SeddlyColors.accentText)
                    Text("Tap + to add commitments manually")
                        .font(.subheadline)
                }
                HStack(spacing: 12) {
                    Image(systemName: "hand.draw.fill").foregroundStyle(SeddlyColors.accentText)
                    Text("Swipe right to mark fulfilled, left to dismiss")
                        .font(.subheadline)
                }
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.up.fill").foregroundStyle(SeddlyColors.accentText)
                    Text("Share screenshots directly to Seddly from any app")
                        .font(.subheadline)
                }
            }
            .padding()
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
                onComplete()
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    // MARK: - Processing

    private func startProcessing() {
        currentStep = 1
        isProcessing = true

        Task {
            let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: .now)
            let recent = await PhotoLibraryService.screenshots(since: cutoff).suffix(3).reversed()
            total = recent.count
            for item in recent {
                // Screenshots that are only in iCloud are skipped here.
                guard let image = try? await PhotoLibraryService.image(for: item.id, allowsDownload: false) else {
                    total -= 1
                    continue
                }
                currentImage = image
                isTextRead = false
                let text = (try? await TextRecognizer.text(in: image)) ?? ""
                isTextRead = true
                // Long enough to follow what is happening.
                try? await Task.sleep(for: .milliseconds(800))
                processedResults.append(Self.result(image: image, text: text, capturedAt: item.createdAt))
            }
            isProcessing = false
            currentStep = 2
        }
    }

    /// The same rules as the real scan.
    private static func result(image: UIImage, text: String, capturedAt: Date) -> CoachResult {
        let category = ClassifierService.classify(text: text)
        let score = RuleFilterService.score(text: text)
        let found = category.shouldProcess ? OnDeviceParser.parse(text, capturedAt: capturedAt) : nil
        let explanation = if text.isEmpty {
            "No readable text found in this screenshot."
        } else if let found {
            "\(found.explanation) “\(found.summary)”"
        } else {
            "There is text, but nothing in it reads like a promise."
        }
        return CoachResult(
            image: image,
            ocrText: String(text.prefix(200)),
            ruleScore: score,
            classification: category.rawValue.replacingOccurrences(of: "_", with: " "),
            commitmentFound: found != nil,
            explanation: explanation
        )
    }
}

// MARK: - Subviews

private struct CoachBullet: View {
    let number: Int
    let text: String
    @ScaledMetric(relativeTo: .caption) private var bulletSize: CGFloat = 24

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: bulletSize, height: bulletSize)
                .background(Color.accentColor)
                .clipShape(Circle())
            Text(text)
                .font(.subheadline)
        }
    }
}

private struct CoachStatusRow: View {
    let icon: String
    let label: String
    let done: Bool
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : icon)
                .foregroundStyle(done ? .green : .secondary)
                .frame(width: iconWidth)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(done ? .primary : .secondary)
        }
    }
}

private struct CoachResultCard: View {
    let result: AICoachView.CoachResult
    @ScaledMetric(relativeTo: .body) private var thumbnailSize: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(uiImage: result.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: thumbnailSize, height: thumbnailSize)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(result.classification.capitalized)
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.systemGray5))
                            .clipShape(Capsule())

                        Text("Score: \(result.ruleScore)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Image(systemName: result.commitmentFound ? "checkmark.circle.fill" : "minus.circle")
                            .foregroundStyle(result.commitmentFound ? .green : .secondary)
                            .font(.caption)
                        Text(result.commitmentFound ? "Commitment detected" : "No commitment")
                            .font(.caption)
                            .foregroundStyle(result.commitmentFound ? .primary : .secondary)
                    }
                }

                Spacer()
            }

            Text(result.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !result.ocrText.isEmpty {
                DisclosureGroup("Extracted text") {
                    Text(result.ocrText)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .font(.caption)
            }
        }
        .padding()
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
