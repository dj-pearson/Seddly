import SwiftUI

/// Says what stays here and what leaves. Keep in line with
/// docs/ARCHITECTURE.md and seddly.com/privacy.
struct PrivacyInfoView: View {
    @State private var access = PhotoLibraryService.access()
    @State private var screenshotCount: Int?
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section("On your device") {
                ExplanationRow(
                    icon: "photo", title: "Your screenshots",
                    detail: "Text is read from them on this device. The images are never sent."
                )
                ExplanationRow(
                    icon: "magnifyingglass", title: "Detection on the free plan",
                    detail: "Promises are found on this device. The free plan needs no account and sends none of your content."
                )
            }

            Section("With Pro") {
                ExplanationRow(
                    icon: "text.bubble", title: "Text you choose to send",
                    detail: "It goes to Seddly's server, hosted by Supabase, and then to Anthropic's Claude AI. You see it first, unless you turned that off."
                )
                ExplanationRow(
                    icon: "person.text.rectangle", title: "What it can contain",
                    detail: "Anything that was on the screen, such as names and phone numbers. You can edit it before it is sent."
                )
                ExplanationRow(
                    icon: "clock", title: "How long Seddly keeps it",
                    detail: "Not at all. The server logs only the time and length of each request."
                )
                ExplanationRow(
                    icon: "clock", title: "How long Anthropic keeps it",
                    detail: "Up to 30 days, it says, with exceptions for the law and its usage policy. By default it doesn't train on the text."
                )
                ExplanationRow(
                    icon: "creditcard", title: "Proof of your purchase",
                    detail: "Signed by Apple and linked to a random ID, so that the server knows your plan."
                )
            }

            Section("With Pro+") {
                ExplanationRow(
                    icon: "arrow.triangle.2.circlepath", title: "Sync, if you sign in",
                    detail: "Your ledger, with the text of each promise and your notes, is stored on Seddly's server. It is encrypted on the way, but not end-to-end."
                )
                ExplanationRow(
                    icon: "doc.text", title: "Dispute summaries",
                    detail: "The name, and the promises, dates, amounts and statuses it covers, go to Seddly's server and Anthropic when you ask for one."
                )
            }

            Section {
                ExplanationRow(
                    icon: "hand.raised", title: "No tracking",
                    detail: "Seddly has no ads and no analytics, and doesn't sell your data."
                )
                NavigationLink("What was sent from this device") { PrivacyAuditView() }
                Link("Privacy details on the web", destination: AppConfiguration.privacyURL)
            }

            Section {
                LabeledContent("Photo access", value: accessLabel)
                if let screenshotCount {
                    LabeledContent("Screenshots Seddly can read", value: screenshotCount, format: .number)
                }
                Button("Change photo access") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .accessibilityHint("Opens the Settings app")
            } header: {
                Text("Photos")
            } footer: {
                Text("iOS can't limit an app to screenshots. Seddly looks only at the Screenshots album.")
            }
        }
        .navigationTitle("How your data is used")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            access = PhotoLibraryService.access()
            if access.canRead { screenshotCount = await PhotoLibraryService.screenshots(since: nil).count }
        }
    }

    private var accessLabel: String {
        switch access {
        case .full: String(localized: "All photos")
        case .limited: String(localized: "Selected photos")
        case .denied: String(localized: "Off")
        case .notAsked: String(localized: "Not asked yet")
        }
    }
}

#Preview {
    NavigationStack { PrivacyInfoView() }.previewServices()
}
