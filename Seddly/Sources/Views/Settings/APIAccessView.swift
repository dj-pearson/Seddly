import SwiftUI

struct APIAccessView: View {
    @Environment(SubscriptionService.self) private var subscriptionService
    @Environment(AccountService.self) private var account
    @State private var copiedEndpoint = false
    @State private var copiedToken = false
    @State private var tokenProblem: String?

    private var baseEndpoint: String? {
        AppConfiguration.backend?.functionsURL.appendingPathComponent("api-commitments").absoluteString
    }

    var body: some View {
        List {
            if subscriptionService.currentTier < .proPlus {
                Section {
                    HStack {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.orange)
                        Text("API access requires a Pro+ subscription.")
                            .font(.subheadline)
                    }
                    NavigationLink("Upgrade to Pro+") {
                        SubscriptionView()
                    }
                }
            } else if !account.isSignedInForSync {
                Section {
                    Text("Sign in with Apple under Settings, Account and Sync, to use the API.")
                }
            } else if let baseEndpoint {
                Section("Endpoint") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(baseEndpoint)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = baseEndpoint
                            copiedEndpoint = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copiedEndpoint = false
                            }
                        } label: {
                            Label(copiedEndpoint ? "Copied!" : "Copy Endpoint", systemImage: copiedEndpoint ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                        }
                    }
                }

                Section("Authentication") {
                    Text("Send this token in the Authorization header. It gives access to your whole ledger and stops working after about an hour, so keep it secret and copy a new one when needed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        copyToken()
                    } label: {
                        Label(copiedToken ? "Copied!" : "Copy Auth Token", systemImage: copiedToken ? "checkmark" : "key")
                    }
                    if let tokenProblem {
                        Text(tokenProblem)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Available Endpoints") {
                    EndpointRow(method: "GET", path: "/", description: "List commitments. Supports ?status=, ?entity=, ?limit=, ?offset= query params.")
                    EndpointRow(method: "GET", path: "/?id=<uuid>", description: "Get a single commitment by ID.")
                    EndpointRow(method: "POST", path: "/", description: "Create a commitment. Required fields: entity_name, summary.")
                    EndpointRow(method: "PATCH", path: "/", description: "Update a commitment. Required: id in body. Optional: entity_name, summary, status, deadline, dollar_amount, notes.")
                    EndpointRow(method: "DELETE", path: "/?id=<uuid>", description: "Delete a commitment by ID.")
                }

                Section("Example — cURL") {
                    Text(curlExample(baseEndpoint))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .background(Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

            } else {
                Text("Online features aren't set up in this build.")
            }
        }
        .navigationTitle("API Access")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func copyToken() {
        tokenProblem = nil
        Task {
            do {
                UIPasteboard.general.string = "Bearer \(try await account.apiToken())"
                copiedToken = true
                try? await Task.sleep(for: .seconds(2))
                copiedToken = false
            } catch {
                tokenProblem = error.localizedDescription
            }
        }
    }

    private func curlExample(_ baseEndpoint: String) -> String {
        """
        curl -X GET \\
          '\(baseEndpoint)?status=pending&limit=10' \\
          -H 'Authorization: Bearer YOUR_TOKEN' \\
          -H 'Content-Type: application/json'
        """
    }
}

private struct EndpointRow: View {
    let method: String
    let path: String
    let description: String

    private var methodColor: Color {
        switch method {
        case "GET": .green
        case "POST": .blue
        case "PATCH": .orange
        case "DELETE": .red
        default: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(method)
                    .font(.caption2.bold().monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(methodColor.opacity(0.15))
                    .foregroundStyle(methodColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(path)
                    .font(.caption.monospaced())
            }
            Text(description)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
