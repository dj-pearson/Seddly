import UIKit

/// Touch feedback, with one meaning per kind.
@MainActor
enum HapticsService {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let notification = UINotificationFeedbackGenerator()

    /// A small change of state.
    static func tap() { impact.impactOccurred(intensity: 0.7) }

    /// Something was saved, fulfilled or bought.
    static func success() { notification.notificationOccurred(.success) }

    static func error() { notification.notificationOccurred(.error) }
}
