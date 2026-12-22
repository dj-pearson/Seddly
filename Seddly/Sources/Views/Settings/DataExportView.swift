import SwiftData
import SwiftUI

struct DataExportView: View {
    @Query(sort: \LocalCommitment.createdAt) private var commitments: [LocalCommitment]
    @State private var format: DataExportService.ExportFormat = .csv
    @State private var file: URL?
    @State private var problem: String?

    var body: some View {
        List {
            if commitments.isEmpty {
                ContentUnavailableView(
                    "Nothing to export", systemImage: "tray",
                    description: Text("Add a commitment first.")
                )
            } else {
                Section {
                    Picker("Format", selection: $format) {
                        Text("Spreadsheet (CSV)").tag(DataExportService.ExportFormat.csv)
                        Text("JSON").tag(DataExportService.ExportFormat.json)
                    }
                    LabeledContent("Commitments", value: commitments.count, format: .number)
                } footer: {
                    Text("The file holds every commitment with its original text and notes. Screenshots aren't included.")
                }
                Section {
                    if let file {
                        ShareLink(item: file) { Label("Share file", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("export.share")
                    }
                    if let problem {
                        FormMessage(text: problem)
                        Button("Try again", action: write)
                    }
                }
            }
        }
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: write)
        .onChange(of: format, write)
    }

    private func write() {
        problem = nil
        do {
            file = try DataExportService.write(commitments, as: format)
        } catch {
            file = nil
            problem = String(
                localized: "The file couldn't be made: \(error.localizedDescription) Free up some storage and try again."
            )
        }
    }
}

#Preview {
    NavigationStack { DataExportView() }.previewServices()
}
