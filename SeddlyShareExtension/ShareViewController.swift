import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Saves shared images.
///
/// Text is read here; the image itself is never stored or sent. On the free
/// plan the promise is found on the device and saved at once. On Pro the text
/// waits in the app's queue, where the user can check it before it is sent.
final class ShareViewController: UIViewController {
    private enum Step {
        case working(done: Int, total: Int)
        case finished(Outcome)
        case failed(String)
    }

    private struct Outcome {
        var saved = 0
        var queued = 0
        /// Kept for review, because the Free plan has no slot left.
        var held = 0
        /// Images without any readable text.
        var unreadable = 0
        /// Items to try again.
        var remaining: [NSItemProvider] = []
        var problem: String?
    }

    private struct Item: Sendable {
        var text: String
        var id = AppConstants.sharedItemPrefix + UUID().uuidString
    }

    private let spinner = UIActivityIndicatorView(style: .large)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let doneButton = UIButton(configuration: .borderedProminent())
    private let retryButton = UIButton(configuration: .bordered())
    private let cancelButton = UIButton(configuration: .bordered())
    private let scrollView = UIScrollView()

    private var total = Outcome()
    private var work: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        buildLayout()
        start(with: sharedProviders())
    }

    // MARK: - Work

    private func sharedProviders() -> [NSItemProvider] {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        return items.flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
    }

    private func start(with providers: [NSItemProvider]) {
        guard !providers.isEmpty else {
            show(.failed(String(localized: "Seddly reads images, and this item doesn't contain one.")))
            return
        }
        // A store the app hasn't created or updated yet is left to the app,
        // before any image is read.
        if case .failure(let error) = SharedModelContainer.shared {
            show(.failed(error.localizedDescription))
            return
        }
        work = Task { await process(providers) }
    }

    /// One at a time: an extension may use little memory, and one large
    /// screenshot already takes a good part of it.
    private func process(_ providers: [NSItemProvider]) async {
        total.remaining = []
        total.problem = nil
        for (index, provider) in providers.enumerated() {
            show(.working(done: index, total: providers.count))
            do {
                let text = try await text(of: provider)
                if Task.isCancelled { return }
                if text.isEmpty {
                    total.unreadable += 1
                } else {
                    try save(Item(text: text))
                }
            } catch {
                total.remaining.append(provider)
                total.problem = error.localizedDescription
                AppLogger.ocr.error("Shared image not saved: \(error.localizedDescription, privacy: .public)")
            }
            if Task.isCancelled { return }
        }
        show(.finished(total))
        guard total.remaining.isEmpty, total.unreadable == 0, total.held == 0 else { return }
        // A VoiceOver user may still be listening to the result: they close it.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled, !UIAccessibility.isVoiceOverRunning { close() }
    }

    private func text(of provider: NSItemProvider) async throws -> String {
        let image = try await thumbnail(of: provider)
        return try await TextRecognizer.text(in: image)
    }

    /// Reads the image from a file instead of loading it into memory, which an
    /// extension has little of. Only the downsampled bitmap is decoded.
    private func thumbnail(of provider: NSItemProvider) async throws -> UIImage {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { @Sendable url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? ServiceFailure.unreadableImage)
                    return
                }
                // The file is removed when this returns, so it is read here.
                if let image = autoreleasepool(invoking: { TextRecognizer.downsampledImage(at: url) }) {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: ServiceFailure.unreadableImage)
                }
            }
        }
    }

    private func save(_ item: Item) throws {
        let context = try SharedModelContainer.shared.get().mainContext
        let tier = AppGroupDefaults.lastKnownTier ?? .free
        let staysOnDevice = AppGroupDefaults.isOfflineModeOn

        // Remembered in both cases, so that nothing shared is ever lost.
        let row = ProcessingQueue(
            screenshotAssetID: item.id, extractedText: item.text, screenshotDate: .now, source: .shareSheet
        )
        row.isAddedByExtension = true
        guard tier < .pro || staysOnDevice else {
            if !AppGroupDefaults.isAutoAnalyzeOn { row.processingStatus = .awaitingReview }
            context.insert(row)
            do {
                try context.save()
            } catch {
                // Or "Try again" would save this one as well as a new one.
                context.rollback()
                throw error
            }
            total.queued += 1
            return
        }
        // Without a clear promise the text goes to review instead of away.
        let draft = OnDeviceParser.parse(item.text, capturedAt: .now).map {
            CommitmentDraft($0, text: item.text, capturedAt: .now, source: .shareSheet, assetID: item.id)
        } ?? CommitmentDraft(
            entityName: OnDeviceParser.unknownCounterparty, summary: String(item.text.prefix(200)),
            fullText: item.text, source: .shareSheet, screenshotAssetID: item.id, screenshotDate: .now, needsReview: true
        )
        row.processingStatus = .completed
        context.insert(row)
        let commitment = try CommitmentStore.shared.add(draft, in: context)
        if commitment.isHeldByPlan {
            total.held += 1
        } else if commitment.needsAIProcessing {
            total.queued += 1
        } else {
            total.saved += 1
        }
    }

    // MARK: - Interface

    private func buildLayout() {
        view.backgroundColor = .systemBackground
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = UIColor(SeddlyColors.muted)
        for label in [titleLabel, detailLabel] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        doneButton.setTitle(String(localized: "Done"), for: .normal)
        doneButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        retryButton.setTitle(String(localized: "Try again"), for: .normal)
        retryButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.start(with: self.total.remaining.isEmpty ? self.sharedProviders() : self.total.remaining)
        }, for: .touchUpInside)
        cancelButton.setTitle(String(localized: "Cancel"), for: .normal)
        cancelButton.addAction(UIAction { [weak self] _ in self?.cancel() }, for: .touchUpInside)
        for button in [doneButton, retryButton, cancelButton] {
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.configuration?.titleLineBreakMode = .byWordWrapping
        }

        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, detailLabel, retryButton, doneButton, cancelButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Scrolls at the largest text sizes, so the buttons stay reachable.
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        view.addSubview(scrollView)
        scrollView.addSubview(stack)
        let content = scrollView.contentLayoutGuide
        let frame = scrollView.frameLayoutGuide
        // Centred while it fits, taller than the screen when it doesn't.
        let fillsScreen = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        fillsScreen.priority = .defaultLow
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor),
            fillsScreen,
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -16),
            doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    private func show(_ step: Step) {
        switch step {
        case .working(let done, let count):
            spinner.startAnimating()
            titleLabel.text = count == 1
                ? String(localized: "Reading your image…")
                : String(localized: "Reading \((done + 1).formatted()) of \(count.formatted())…")
            detailLabel.text = nil
            // The spinner says what the title says.
            spinner.accessibilityLabel = titleLabel.text
            doneButton.isHidden = true
            retryButton.isHidden = true
            cancelButton.isHidden = false
        case .finished(let result):
            spinner.stopAnimating()
            titleLabel.text = result.saved + result.queued + result.held > 0
                ? String(localized: "Saved to Seddly") : String(localized: "Nothing was saved")
            detailLabel.text = Self.details(result)
            doneButton.isHidden = false
            retryButton.isHidden = result.remaining.isEmpty
            cancelButton.isHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
        case .failed(let reason):
            spinner.stopAnimating()
            titleLabel.text = String(localized: "Nothing was saved")
            detailLabel.text = reason
            doneButton.isHidden = false
            retryButton.isHidden = true
            cancelButton.isHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
        }
    }

    private static func details(_ result: Outcome) -> String {
        var lines: [String] = []
        if result.saved > 0 { lines.append(String(localized: "\(result.saved) added to your ledger.")) }
        if result.queued > 0 { lines.append(String(localized: "\(result.queued) waiting in Seddly. Open the app to continue.")) }
        if result.held > 0 {
            lines.append(String(
                localized: "Waiting for review in Seddly: \(result.held). The Free plan tracks \(AppConstants.maxFreeCommitments) active promises. Finish one or upgrade to keep more."
            ))
        }
        if result.unreadable > 0 { lines.append(String(localized: "\(result.unreadable) had no readable text.")) }
        if !result.remaining.isEmpty {
            let reason = result.problem ?? String(localized: "Unknown error")
            lines.append(String(localized: "\(result.remaining.count) couldn't be saved: \(reason)"))
        }
        return lines.joined(separator: "\n")
    }

    private func close() {
        work?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Stops after the current image. What was saved before stays saved.
    private func cancel() {
        work?.cancel()
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}
