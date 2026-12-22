import SwiftUI

struct APIAccessView: View {
    @Environment(SubscriptionService.self) private var subscription
    @Environment(AccountService.self) private var account
    @State private var copied: Copied?
    @State private var problem: String?

    private enum Copied { case address, token }

    private struct Endpoint: Identifiable {
        let method: String
        let path: String
        let detail: LocalizedStringKey
        var id: String { method + path }
    }

    private static let endpoints = [
        Endpoint(method: "GET", path: "/", detail: "Lists commitments. Accepts status, entity, limit and offset."),
        Endpoint(method: "GET", path: "/?id=<uuid>", detail: "Returns one commitment."),
        Endpoint(method: "POST", path: "/", detail: "Creates a commitment. Needs entity_name and summary."),
        Endpoint(method: "PATCH", path: "/", detail: "Changes a commitment. Needs id."),
        Endpoint(method: "DELETE", path: "/?id=<uuid>", detail: "Deletes a commitment."),
    ]

    private var address: String? {
        AppConfiguration.backend?.functionsURL.appendingPathComponent("api-commitments").absoluteString
    }

    var body: some View {
        List {
            if subscription.currentTier < .proPlus {
                Section {
                    Text("Read and change your ledger from your own tools. The API comes with Pro+.")
                    NavigationLink("See plans") { SubscriptionView() }
                }
            } else if !account.isSignedInForSync {
                Text("The API works with your synced ledger. Go back to Settings and sign in with Apple first.")
            } else if let address {
                sections(address)
            } else {
                Text("Online features aren't set up in this build.")
            }
        }
        .navigationTitle("API access")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func sections(_ address: String) -> some View {
        Section("Address") {
            Text(address)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
            Button(copied == .address ? "Copied" : "Copy address", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = address
                confirm(.address)
            }
        }
        Section {
            Button(copied == .token ? "Copied" : "Copy token", systemImage: "key") {
                Task { await copyToken() }
            }
            if let problem { FormMessage(text: problem) }
        } header: {
            Text("Token")
        } footer: {
            Text("Send it in the Authorization header. It gives access to your whole ledger and works for about an hour. Keep it secret.")
        }
        Section("Requests") {
            ForEach(Self.endpoints) { endpoint in
                VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
                    Text(verbatim: "\(endpoint.method) \(endpoint.path)")
                        .font(.footnote.monospaced().weight(.semibold))
                    Text(endpoint.detail)
                        .font(.footnote)
                        .foregroundStyle(SeddlyColors.muted)
                }
                .accessibilityElement(children: .combine)
            }
        }
        Section("Example") {
            Text(verbatim: "curl '\(address)?status=pending&limit=10' \\\n  -H 'Authorization: Bearer YOUR_TOKEN'")
                .font(.footnote.monospaced())
                .textSelection(.enabled)
        }
    }

    private func copyToken() async {
        problem = nil
        do {
            // Not to other devices, and gone from the clipboard after a while.
            UIPasteboard.general.setItems(
                [[UIPasteboard.typeAutomatic: "Bearer \(try await account.apiToken())"]],
                options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)]
            )
            confirm(.token)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func confirm(_ item: Copied) {
        copied = item
        HapticsService.success()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
    }
}

#Preview {
    NavigationStack { APIAccessView() }.previewServices()
}
