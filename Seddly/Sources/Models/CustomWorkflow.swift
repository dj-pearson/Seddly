import Foundation
import SwiftData

@Model
final class CustomWorkflow {
    @Attribute(.unique) var id: UUID
    var name: String
    var steps: [String]
    var isDefault: Bool
    var createdAt: Date

    init(name: String, steps: [String], isDefault: Bool = false) {
        self.id = UUID()
        self.name = name
        self.steps = steps
        self.isDefault = isDefault
        self.createdAt = .now
    }

    static let presets: [(name: String, steps: [String])] = [
        (
            String(localized: "Housing"),
            [
                String(localized: "Reported"), String(localized: "Acknowledged"),
                String(localized: "Scheduled"), String(localized: "In progress"),
                String(localized: "Completed"), String(localized: "Escalated"),
            ]
        ),
        (
            String(localized: "Payment"),
            [
                String(localized: "Invoiced"), String(localized: "Reminded"),
                String(localized: "Promised"), String(localized: "Partly paid"),
                String(localized: "Paid"), String(localized: "In collection"),
            ]
        ),
        (
            String(localized: "Repair"),
            [
                String(localized: "Requested"), String(localized: "Quoted"),
                String(localized: "Scheduled"), String(localized: "In progress"),
                String(localized: "Completed"), String(localized: "Warranty claim"),
            ]
        ),
        (
            String(localized: "Insurance claim"),
            [
                String(localized: "Filed"), String(localized: "Under review"),
                String(localized: "More information needed"), String(localized: "Approved"),
                String(localized: "Paid out"), String(localized: "Denied"),
            ]
        ),
    ]
}
