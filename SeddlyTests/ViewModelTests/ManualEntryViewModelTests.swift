import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("ManualEntryViewModel Tests")
struct ManualEntryViewModelTests {
    @Test("A new form has changes once something is typed or chosen")
    func newFormChanges() {
        let vm = ManualEntryViewModel()
        #expect(!vm.hasChanges)
        vm.entityName = "Landlord"
        #expect(vm.hasChanges)
        vm.entityName = "  "
        #expect(!vm.hasChanges)
        vm.hasDeadline = true
        #expect(vm.hasChanges)
        vm.hasDeadline = false
        vm.category = .housing
        #expect(vm.hasChanges)
    }

    @Test("An edited form has changes only where it differs")
    func editChanges() {
        let original = LocalCommitment(
            entityName: "Landlord", summary: "Fix the AC", fullText: "Fix the AC", deadline: TestStore.days(3)
        )
        let vm = ManualEntryViewModel(editing: original)
        #expect(!vm.hasChanges)
        vm.summary = "Fix the AC and the heater"
        #expect(vm.hasChanges)
        vm.summary = "Fix the AC"
        #expect(!vm.hasChanges)
        vm.notes = "Called twice"
        #expect(vm.hasChanges)
    }

    @Test("Validation requires entity name and summary")
    func validation() {
        let vm = ManualEntryViewModel()

        vm.entityName = ""
        vm.summary = ""
        #expect(vm.isValid == false)

        vm.entityName = "Landlord"
        vm.summary = ""
        #expect(vm.isValid == false)

        vm.entityName = ""
        vm.summary = "Fix the AC"
        #expect(vm.isValid == false)

        vm.entityName = "Landlord"
        vm.summary = "Fix the AC"
        #expect(vm.isValid == true)
    }

    @Test("Whitespace-only input is invalid")
    func whitespaceValidation() {
        let vm = ManualEntryViewModel()
        vm.entityName = "   "
        vm.summary = "   "
        #expect(vm.isValid == false)
    }

    @Test("Saves what was typed, with a day-long deadline")
    func create() throws {
        let context = try TestStore.context()
        let vm = ManualEntryViewModel(locale: Locale(identifier: "en_US"))
        vm.entityName = " Landlord "
        vm.summary = "Fix the AC"
        vm.dollarAmount = "$1,250.50"
        vm.hasDeadline = true
        vm.deadline = .now
        let commitment = try vm.save(in: context, store: CommitmentStore { nil })

        #expect(commitment.entityName == "Landlord")
        #expect(commitment.dollarAmount == Decimal(string: "1250.50"))
        #expect(commitment.source == .manual)
        #expect(commitment.isOverdue == false)
        #expect(try context.fetchCount(FetchDescriptor<LocalCommitment>()) == 1)
    }

    @Test("Amounts are read and shown the way the user's region writes them")
    func regionalAmount() throws {
        let context = try TestStore.context()
        let german = Locale(identifier: "de_DE")
        let vm = ManualEntryViewModel(locale: german)
        vm.entityName = "Vermieter"
        vm.summary = "Kaution"
        vm.dollarAmount = "1.250,50"
        let commitment = try vm.save(in: context, store: CommitmentStore { nil })
        #expect(commitment.dollarAmount == Decimal(string: "1250.50"))
        #expect(ManualEntryViewModel(editing: commitment, locale: german).dollarAmount == "1250,5")

        vm.dollarAmount = "about ten"
        #expect(vm.dollarAmountError != nil)
        #expect(!vm.isValid)
    }

    @Test("Editing changes the same commitment and keeps the rest")
    func edit() throws {
        let context = try TestStore.context()
        let store = CommitmentStore { nil }
        let original = try store.add(
            CommitmentDraft(entityName: "Acme", summary: "Pay", fullText: "We will pay", deadline: .now, source: .auto),
            in: context
        )
        let vm = ManualEntryViewModel(editing: original)
        vm.entityName = "Acme Corp"
        vm.hasDeadline = false
        try vm.save(in: context, store: store)

        #expect(try context.fetchCount(FetchDescriptor<LocalCommitment>()) == 1)
        #expect(original.person?.name == "Acme Corp")
        #expect(original.deadline == nil)
        #expect(original.fullText == "We will pay")
        #expect(original.source == .auto)
    }

    @Test("Pasted text fills the form and is kept as the original")
    func paste() throws {
        let context = try TestStore.context()
        let vm = ManualEntryViewModel(locale: Locale(identifier: "en_US"))
        let text = "From: Dana Lee\nI'll refund the $45 by March 20, 2030."
        vm.fill(from: text)
        #expect(vm.dollarAmount == "45")
        #expect(vm.hasDeadline)
        vm.entityName = "Dana Lee"
        #expect(try vm.save(in: context, store: CommitmentStore { nil }).fullText == text)
    }
}
