import SwiftUI

enum SeddlySpacing {
    /// 2 pt, inside tags.
    static let xxs: CGFloat = 2
    /// 4 pt, between lines that belong together.
    static let xs: CGFloat = 4
    /// 8 pt, between an icon and its text.
    static let md: CGFloat = 8
    /// 12 pt, between parts of a card.
    static let lg: CGFloat = 12
    /// 16 pt, screen edges.
    static let xl: CGFloat = 16
    /// 24 pt, between groups.
    static let xxl: CGFloat = 24
}

enum SeddlyRadius {
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
}

/// Smallest side of anything that can be tapped.
enum SeddlySize {
    static let target: CGFloat = 44
}

// MARK: - Motion

@MainActor
enum SeddlyMotion {
    /// Animates a state change, or applies it at once when the user asked for
    /// less motion.
    static func run(_ change: () -> Void) {
        if UIAccessibility.isReduceMotionEnabled {
            change()
        } else {
            withAnimation(.easeInOut(duration: 0.25), change)
        }
    }
}

// MARK: - Announcements

@MainActor
enum SeddlyAnnouncement {
    /// Tells VoiceOver that something finished, without moving focus.
    /// - Parameter isImportant: Speaks over other speech, also when focus
    ///   moves at the same moment.
    static func post(_ text: String, isImportant: Bool = false) {
        var speech = AttributedString(text)
        if isImportant { speech.accessibilitySpeechAnnouncementPriority = .high }
        AccessibilityNotification.Announcement(speech).post()
    }
}

// MARK: - Tag

/// Small label on a pale background, for statuses.
struct TagView: View {
    let text: String
    let color: Color
    let wash: Color

    init(_ text: String, color: Color = SeddlyColors.accentText, wash: Color = SeddlyColors.accentWash) {
        self.text = text
        self.color = color
        self.wash = wash
    }

    init(status: CommitmentStatus, customLabel: String? = nil) {
        self.init(customLabel ?? status.label, color: SeddlyColors.status(status), wash: SeddlyColors.wash(status))
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, SeddlySpacing.md)
            .padding(.vertical, SeddlySpacing.xxs)
            .background(wash, in: Capsule())
    }
}

// MARK: - Buttons

/// The main action of a screen.
struct SeddlyPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, SeddlySpacing.xl)
            .padding(.vertical, SeddlySpacing.lg)
            .frame(maxWidth: .infinity, minHeight: SeddlySize.target)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.85 : isEnabled ? 1 : 0.5)
    }
}

/// An alternative next to a primary button.
struct SeddlySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, SeddlySpacing.xl)
            .padding(.vertical, SeddlySpacing.lg)
            .frame(maxWidth: .infinity, minHeight: SeddlySize.target)
            .background(SeddlyColors.accentWash, in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
            .foregroundStyle(SeddlyColors.accentText)
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.5)
    }
}

extension ButtonStyle where Self == SeddlyPrimaryButtonStyle {
    static var seddlyPrimary: SeddlyPrimaryButtonStyle { SeddlyPrimaryButtonStyle() }
}

extension ButtonStyle where Self == SeddlySecondaryButtonStyle {
    static var seddlySecondary: SeddlySecondaryButtonStyle { SeddlySecondaryButtonStyle() }
}

// MARK: - Rows

/// A choice in a list, with a checkmark and the matching VoiceOver trait.
struct ChoiceRow: View {
    let title: String
    let icon: String?
    let isSelected: Bool
    let action: () -> Void

    init(_ title: String, icon: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                if let icon { Label(title, systemImage: icon) } else { Text(title) }
                Spacer(minLength: SeddlySpacing.md)
                Image(systemName: "checkmark")
                    .foregroundStyle(SeddlyColors.accentText)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An icon with a heading and an explanation.
struct ExplanationRow: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(SeddlyColors.muted)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(SeddlyColors.accentText)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A problem or hint inside a form. The icon carries the meaning too, not only
/// the colour.
struct FormMessage: View {
    enum Kind { case error, warning }

    let text: String
    var kind = Kind.error

    var body: some View {
        Label(text, systemImage: kind == .error ? "exclamationmark.circle" : "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(kind == .error ? SeddlyColors.overdue : SeddlyColors.pending)
    }
}
