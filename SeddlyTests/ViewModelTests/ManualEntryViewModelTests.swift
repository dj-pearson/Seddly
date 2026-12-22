import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("ManualEntryViewModel Tests")
struct ManualEntryViewModelTests {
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

    @Test("Reset clears all fields")
    func reset() {
        let vm = ManualEntryViewModel()
        vm.entityName = "Test"
        vm.summary = "Something"
        vm.hasDeadline = true
        vm.deadline = .now
        vm.dollarAmount = "$500"
        vm.notes = "Some notes"

        vm.reset()

        #expect(vm.entityName.isEmpty)
        #expect(vm.summary.isEmpty)
        #expect(vm.hasDeadline == false)
        #expect(vm.deadline == nil)
        #expect(vm.dollarAmount.isEmpty)
        #expect(vm.notes.isEmpty)
    }

    @Test("Saves what was typed, with a day-long deadline")
    func create() throws {
        let context = try TestStore.context()
        let vm = ManualEntryViewModel()
        vm.entityName = " Landlord "
        vm.summary = "Fix the AC"
        vm.dollarAmount = "$1,250.50"
        vm.hasDeadline = true
        vm.deadline = .now
        let commitment = try vm.createCommitment(in: context, store: CommitmentStore())

        #expect(commitment.entityName == "Landlord")
        #expect(commitment.dollarAmount == Decimal(string: "1250.50"))
        #expect(commitment.source == .manual)
        #expect(commitment.isOverdue == false)
        #expect(try context.fetchCount(FetchDescriptor<LocalCommitment>()) == 1)
    }
}
