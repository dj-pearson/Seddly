#if DEBUG
import Foundation
import SwiftData

/// Prepares the app for `SeddlyUITests`. See `LaunchArguments`.
@MainActor
enum UITestSupport {
    static func resetSettings() {
        let domains = [Bundle.main.bundleIdentifier, AppConstants.appGroupIdentifier]
        for domain in domains.compactMap(\.self) {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
    }

    private struct Sample {
        let name: String
        let promise: String
        let dueInDays: Int?
        var status = CommitmentStatus.pending
        let ageInDays: Int
    }

    private static let samples = [
        Sample(name: "Northside Rentals", promise: "Fix the heater", dueInDays: -2, ageInDays: 5),
        Sample(name: "Northside Rentals", promise: "Repair the front door", dueInDays: -9, status: .fulfilled, ageInDays: 12),
        Sample(name: "Alex Doe", promise: "Send the signed lease", dueInDays: 3, ageInDays: 1),
        Sample(name: "Old Harbor Movers", promise: "Refund the deposit", dueInDays: nil, status: .fulfilled, ageInDays: 45),
    ]

    static func addSamples(in context: ModelContext, store: CommitmentStore) throws {
        func day(_ offset: Int) -> Date? { Calendar.current.date(byAdding: .day, value: offset, to: .now) }
        for sample in samples {
            let commitment = try store.add(CommitmentDraft(
                entityName: sample.name, summary: sample.promise, fullText: sample.promise,
                deadline: sample.dueInDays.flatMap(day), source: .manual
            ), in: context)
            store.update(commitment) {
                if sample.status != .pending { $0.status = sample.status }
                $0.createdAt = day(-sample.ageInDays) ?? .now
            }
        }
    }
}
#endif
