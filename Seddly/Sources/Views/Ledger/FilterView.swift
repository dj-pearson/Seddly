import SwiftData
import SwiftUI

struct FilterView: View {
    @Bindable var viewModel: LedgerViewModel
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LocalEntity.name) private var people: [LocalEntity]

    var body: some View {
        NavigationStack {
            List {
                Section("Status") {
                    ChoiceRow(String(localized: "Any"), isSelected: viewModel.filterStatus == nil) { viewModel.filterStatus = nil }
                    ForEach(CommitmentStatus.allCases) { status in
                        ChoiceRow(status.label, icon: status.icon, isSelected: viewModel.filterStatus == status) {
                            viewModel.filterStatus = status
                        }
                    }
                }

                Section("Person or company") {
                    Picker("Name", selection: $viewModel.filterEntityName) {
                        Text("Anyone").tag(String?.none)
                        ForEach(people) { Text($0.name).tag(Optional($0.name)) }
                    }
                }

                Section("Category") {
                    Picker("Category", selection: $viewModel.filterCategory) {
                        Text("Any").tag(CommitmentCategory?.none)
                        ForEach(CommitmentCategory.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                }

                Section("Deadline") {
                    Toggle("Only with a deadline", isOn: $viewModel.filterHasDeadlineOnly)
                }

                amountSection
                dateSection

                Section {
                    Button("Clear filters", role: .destructive) { viewModel.clearFilters() }
                        .disabled(!viewModel.isNarrowed)
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var amountSection: some View {
        Section {
            LabeledContent("At least") {
                TextField("Any", value: $viewModel.filterAmountMin, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Smallest amount")
            }
            LabeledContent("At most") {
                TextField("Any", value: $viewModel.filterAmountMax, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Largest amount")
            }
            if let minimum = viewModel.filterAmountMin, let maximum = viewModel.filterAmountMax, minimum > maximum {
                FormMessage(text: String(localized: "The smallest amount is larger than the largest."))
            }
        } header: {
            Text("Amount in US dollars")
        }
    }

    private var dateSection: some View {
        Section("Date added") {
            Toggle("Only a period", isOn: Binding(
                read: { viewModel.filterDateStart != nil },
                write: { isOn in
                    viewModel.filterDateStart = isOn ? Calendar.current.date(byAdding: .month, value: -1, to: .now) : nil
                    viewModel.filterDateEnd = isOn ? .now : nil
                }
            ))
            if let start = viewModel.filterDateStart {
                DatePicker(
                    "From", selection: Binding(read: { start }, write: { viewModel.filterDateStart = $0 }),
                    displayedComponents: .date
                )
                DatePicker(
                    "To", selection: Binding(
                        read: { viewModel.filterDateEnd ?? .now }, write: { viewModel.filterDateEnd = $0 }
                    ),
                    in: start...,
                    displayedComponents: .date
                )
            }
        }
    }
}
