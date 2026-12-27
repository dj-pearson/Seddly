import SwiftUI

/// The one place above the tab bar where the ledger tells the user something.
struct LedgerNoticeSlot: View {
    let viewModel: LedgerViewModel
    let notice: LedgerNotice?
    let visible: [LocalCommitment]
    let onAct: (LedgerNotice) -> Void
    let onBulkEdit: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverRunning
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlRunning

    /// Nil keeps the undo bar until the next change.
    private var undoLifetime: Duration? {
        LedgerNotice.undoLifetime(isVoiceOverRunning: isVoiceOverRunning, isSwitchControlRunning: isSwitchControlRunning)
    }

    var body: some View {
        Group {
            if viewModel.isSelecting {
                BulkActionBar(viewModel: viewModel, visible: visible, onMore: onBulkEdit)
            } else if let undo = viewModel.undo {
                NoticeBar(icon: "arrow.uturn.backward", text: undo.message, actionTitle: String(localized: "Undo")) {
                    SeddlyMotion.run { viewModel.performUndo() }
                }
                .task(id: undo.id) {
                    SeddlyAnnouncement.post(undo.message)
                }
                .task(id: UndoTimer(id: undo.id, lifetime: undoLifetime)) {
                    guard let lifetime = undoLifetime else { return }
                    try? await Task.sleep(for: lifetime)
                    if !Task.isCancelled { SeddlyMotion.run { viewModel.forgetUndo() } }
                }
            } else if let notice {
                bar(for: notice)
            }
        }
        .padding(.horizontal, SeddlySpacing.xl)
        .padding(.bottom, SeddlySpacing.md)
        .onChange(of: notice) { old, new in
            if let text = LedgerNotice.announcement(from: old, to: new) {
                SeddlyAnnouncement.post(text)
            }
        }
    }

    /// Restarts the countdown when VoiceOver or Switch Control is turned on or off.
    private struct UndoTimer: Equatable {
        let id: UUID
        let lifetime: Duration?
    }

    @ViewBuilder
    private func bar(for notice: LedgerNotice) -> some View {
        switch notice {
        case .processing:
            NoticeBar(icon: nil, text: String(localized: "Reading screenshots…"))
        case .approveTexts(let count):
            NoticeBar(
                icon: "eye", text: String(localized: "\(count) texts wait for your OK before AI analysis"),
                actionTitle: String(localized: "Review")
            ) { onAct(notice) }
        case .review(let count):
            NoticeBar(
                icon: "checklist", text: String(localized: "\(count) items to review"),
                actionTitle: String(localized: "Review")
            ) { onAct(notice) }
        case .found(let count):
            NoticeBar(icon: "checkmark.circle", text: String(localized: "Found \(count) new commitments"))
        case .offline:
            NoticeBar(icon: "wifi.slash", text: String(localized: "You're offline. AI and sync continue later."))
        case .freeLimit:
            NoticeBar(
                icon: "tray.full",
                text: String(localized: "The Free plan tracks \(AppConstants.maxFreeCommitments) active promises. Finish one or upgrade to add more."),
                actionTitle: String(localized: "See plans")
            ) { onAct(notice) }
        }
    }
}

struct NoticeBar: View {
    /// Nil shows that work is going on.
    let icon: String?
    let text: String
    var actionTitle: String?
    var action: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility sizes the text gets the whole width.
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SeddlySpacing.md))
            : AnyLayout(HStackLayout(spacing: SeddlySpacing.lg))
    }

    var body: some View {
        layout {
            if let icon {
                Image(systemName: icon)
                    .foregroundStyle(SeddlyColors.accentText)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SeddlyColors.accentText)
                    .frame(minWidth: SeddlySize.target, minHeight: SeddlySize.target)
                    .accessibilityIdentifier("ledger.notice.action")
            }
        }
        .padding(.horizontal, SeddlySpacing.xl)
        .padding(.vertical, typeSize.isAccessibilitySize ? SeddlySpacing.lg : SeddlySpacing.xs)
        .frame(minHeight: SeddlySize.target)
        .noticeBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ledger.notice")
    }
}

private struct BulkActionBar: View {
    let viewModel: LedgerViewModel
    let visible: [LocalCommitment]
    let onMore: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var count: Int { viewModel.selectedCommitments.count }
    private var isStacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        layout {
            Button("Select all") { viewModel.selectAll(viewModel.sortedCommitments(visible)) }
                .frame(minHeight: SeddlySize.target)
            gap
            Button("Fulfilled") { finish(as: .fulfilled) }
                .frame(minHeight: SeddlySize.target)
                .disabled(count < 1)
            gap
            Button("Dismiss") { finish(as: .dismissed) }
                .frame(minHeight: SeddlySize.target)
                .disabled(count < 1)
            gap
            Button("More", action: onMore)
                .frame(minHeight: SeddlySize.target)
                .disabled(count < 1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(SeddlyColors.accentText)
        .frame(maxWidth: isStacked ? .infinity : nil, minHeight: SeddlySize.target, alignment: .leading)
        .padding(.horizontal, SeddlySpacing.xl)
        .padding(.vertical, isStacked ? SeddlySpacing.md : 0)
        .noticeBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(count) selected items")
    }

    /// Spreads the buttons out in a row. A stack needs no gaps.
    @ViewBuilder private var gap: some View {
        if !isStacked { Spacer() }
    }

    private func finish(as status: CommitmentStatus) {
        let items = viewModel.selected(in: visible)
        SeddlyMotion.run {
            viewModel.performUndoably(String(localized: "Changed \(items.count) items"), on: items) {
                viewModel.finishSelected(in: items, as: status)
            }
        }
        HapticsService.success()
    }
}

extension View {
    func noticeBackground() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
            .overlay(RoundedRectangle(cornerRadius: SeddlyRadius.medium).strokeBorder(Color(.separator), lineWidth: 0.5))
    }
}
