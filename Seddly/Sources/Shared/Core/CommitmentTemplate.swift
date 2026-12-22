import Foundation

struct CommitmentTemplate: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let icon: String
    let category: CommitmentCategory
    let defaultSummary: String
    let suggestedDeadlineDays: Int?
    let hasDollarAmount: Bool

    static let allTemplates: [CommitmentTemplate] = [
        CommitmentTemplate(
            name: String(localized: "Lease / Rental Promise"),
            icon: "house",
            category: .housing,
            defaultSummary: String(localized: "Promised to complete repair/maintenance"),
            suggestedDeadlineDays: 14,
            hasDollarAmount: false
        ),
        CommitmentTemplate(
            name: String(localized: "Security Deposit Return"),
            icon: "banknote",
            category: .housing,
            defaultSummary: String(localized: "Promised to return security deposit"),
            suggestedDeadlineDays: 30,
            hasDollarAmount: true
        ),
        CommitmentTemplate(
            name: String(localized: "Payment Agreement"),
            icon: "dollarsign.circle",
            category: .freelance,
            defaultSummary: String(localized: "Agreed to pay invoice"),
            suggestedDeadlineDays: 30,
            hasDollarAmount: true
        ),
        CommitmentTemplate(
            name: String(localized: "Service Guarantee"),
            icon: "wrench.and.screwdriver",
            category: .purchases,
            defaultSummary: String(localized: "Guaranteed service/repair completion"),
            suggestedDeadlineDays: 7,
            hasDollarAmount: false
        ),
        CommitmentTemplate(
            name: String(localized: "Delivery Window"),
            icon: "shippingbox",
            category: .purchases,
            defaultSummary: String(localized: "Promised delivery by specified date"),
            suggestedDeadlineDays: 7,
            hasDollarAmount: false
        ),
        CommitmentTemplate(
            name: String(localized: "Warranty Claim"),
            icon: "shield.checkered",
            category: .purchases,
            defaultSummary: String(localized: "Accepted warranty claim for replacement/repair"),
            suggestedDeadlineDays: 14,
            hasDollarAmount: false
        ),
        CommitmentTemplate(
            name: String(localized: "Refund Promise"),
            icon: "arrow.counterclockwise.circle",
            category: .purchases,
            defaultSummary: String(localized: "Promised refund"),
            suggestedDeadlineDays: 10,
            hasDollarAmount: true
        ),
        CommitmentTemplate(
            name: String(localized: "Insurance Claim"),
            icon: "shield",
            category: .insurance,
            defaultSummary: String(localized: "Committed to processing claim"),
            suggestedDeadlineDays: 30,
            hasDollarAmount: true
        ),
        CommitmentTemplate(
            name: String(localized: "Medical Appointment / Follow-Up"),
            icon: "cross.case",
            category: .medical,
            defaultSummary: String(localized: "Scheduled follow-up or procedure"),
            suggestedDeadlineDays: 14,
            hasDollarAmount: false
        ),
    ]
}
