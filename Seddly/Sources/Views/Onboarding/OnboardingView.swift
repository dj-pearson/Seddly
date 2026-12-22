import SwiftUI

struct OnboardingView: View {
    @Environment(AppServices.self) private var services
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var viewModel = OnboardingViewModel()

    var body: some View {
        switch viewModel.stage {
        case .pages:
            VStack(spacing: 0) {
                header
                ScrollView {
                    page
                        .frame(maxWidth: 480, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(SeddlySpacing.xxl)
                }
                actions
                    .frame(maxWidth: 480)
                    .padding(.horizontal, SeddlySpacing.xxl)
                    .padding(.vertical, SeddlySpacing.xl)
            }
        case .example:
            AICoachView { viewModel.stage = .backfill }
        case .backfill:
            BackfillView { hasCompletedOnboarding = true }
        }
    }

    // MARK: - Frame

    private var header: some View {
        VStack(spacing: SeddlySpacing.xs) {
            HStack {
                Button {
                    SeddlyMotion.run { viewModel.goBack() }
                } label: {
                    Label("Back", systemImage: "chevron.backward")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: SeddlySize.target, minHeight: SeddlySize.target)
                }
                .opacity(viewModel.isFirst ? 0 : 1)
                .disabled(viewModel.isFirst)
                .accessibilityHidden(viewModel.isFirst)
                Spacer()
                Button("Skip") { finish() }
                    .frame(minWidth: SeddlySize.target, minHeight: SeddlySize.target)
                    .accessibilityIdentifier("onboarding.skip")
            }
            .foregroundStyle(SeddlyColors.accentText)
            ProgressView(value: Double(viewModel.page.rawValue + 1), total: Double(OnboardingViewModel.Page.allCases.count))
                .accessibilityLabel("Step \(viewModel.page.rawValue + 1) of \(OnboardingViewModel.Page.allCases.count)")
        }
        .padding(.horizontal, SeddlySpacing.xl)
    }

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch viewModel.page {
        case .welcome:
            OnboardingPage(icon: "checkmark.shield", title: "Keep track of what people promised you") {
                Text("Seddly saves who said what and by when, reminds you, and keeps the record in case you need it.")
            }
        case .howItWorks:
            OnboardingPage(icon: "text.viewfinder", title: "How it works") {
                ExplanationRow(
                    icon: "square.and.arrow.up", title: "Share a screenshot",
                    detail: "Seddly finds the promise in the text. You can also type one in."
                )
                ExplanationRow(
                    icon: "bell", title: "Get reminded", detail: "Before a deadline, and when it has passed."
                )
                ExplanationRow(
                    icon: "doc.text", title: "Keep the record",
                    detail: "See everything one person or company promised, in order."
                )
            }
        case .privacy:
            OnboardingPage(icon: "hand.raised", title: "Your screenshots stay on your device") {
                ExplanationRow(
                    icon: "iphone", title: "Free plan", detail: "Text is read and checked on this device. No account needed."
                )
                ExplanationRow(
                    icon: "text.bubble", title: "With Pro",
                    detail: "You can send the text of a screenshot to Seddly's server, hosted by Supabase, and to Anthropic's Claude AI. You see it first and decide."
                )
                ExplanationRow(
                    icon: "arrow.triangle.2.circlepath", title: "With Pro+",
                    detail: "If you sign in, your ledger is stored on Seddly's server to sync your devices."
                )
            }
        case .photos:
            OnboardingPage(icon: "photo.on.rectangle", title: "Look for promises you already have?") {
                Text("With photo access, Seddly can check screenshots you took before. It looks only at the Screenshots album. With Pro, it also checks new ones when you open the app.")
                Text("Sharing a screenshot to Seddly works without this.")
                    .foregroundStyle(SeddlyColors.muted)
            }
        case .notifications:
            OnboardingPage(icon: "bell.badge", title: "Be reminded of deadlines?") {
                Text("Seddly can notify you before a deadline, when one has passed, and with a short summary once a day.")
            }
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: SeddlySpacing.md) {
            switch viewModel.page {
            case .welcome, .howItWorks, .privacy:
                Button("Continue", action: advance)
                    .buttonStyle(.seddlyPrimary)
                    .accessibilityIdentifier("onboarding.continue")
            case .photos:
                Button("Choose photo access") {
                    Task {
                        await viewModel.requestPhotoAccess()
                        advance()
                    }
                }
                .buttonStyle(.seddlyPrimary)
                .disabled(viewModel.isRequestingPermission)
                Button("Not now", action: advance)
                    .buttonStyle(.seddlySecondary)
                    .accessibilityIdentifier("onboarding.notNow")
            case .notifications:
                Button("Turn on reminders") {
                    Task {
                        await services.prepareReminders()
                        finish()
                    }
                }
                .buttonStyle(.seddlyPrimary)
                Button("Not now", action: finish)
                    .buttonStyle(.seddlySecondary)
                    .accessibilityIdentifier("onboarding.notNow")
            }
        }
    }

    private func advance() { SeddlyMotion.run { viewModel.advance() } }

    private func finish() {
        if viewModel.photoAccess.canRead {
            viewModel.stage = .example
        } else {
            hasCompletedOnboarding = true
        }
    }
}

private struct OnboardingPage<Content: View>: View {
    let icon: String
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xl) {
            Image(systemName: icon)
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(SeddlyColors.accentText)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    OnboardingView().previewServices()
}
