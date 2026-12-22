import SwiftUI

/// The one place above the tab bar where the ledger tells the user something.
struct LedgerNoticeSlot: View {
    let viewModel: LedgerViewModel
    let notice: LedgerNotice?
    let visible: [LocalCommitment]
    let onAct: (LedgerNotice) -> Void
    let onBulkEdit: () -> Void

    var body: some View {
        Group {
            if viewModel.isSelecting {
                BulkActionBar(viewModel: viewModel, visible: visible, onMore: onBulkEdit)
            } else if let undo = viewModel.undo {
                NoticeBar(icon: "arrow.uturn.backward", text: undo.message, actionTitle: String(localized: "Undo")) {
                    SeddlyMotion.run { viewModel.performUndo() }
                }
                .task(id: undo.id) {
                    UIAccessibility.post(notification: .announcement, argument: undo.message)
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled { SeddlyMotion.run { viewModel.forgetUndo() } }
                }
            } else if let notice {
                bar(for: notice)
            }
        }
        .padding(.horizontal, SeddlySpacing.xl)
        .padding(.bottom, SeddlySpacing.md)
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

private struct NoticeBar: View {
    /// Nil shows that work is going on.
    let icon: String?
    let text: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: SeddlySpacing.lg) {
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
        .padding(.vertical, SeddlySpacing.xs)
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

    private var count: Int { viewModel.selectedCommitments.count }

    var body: some View {
        HStack {
            Button("Select all") { viewModel.selectAll(viewModel.sortedCommitments(visible)) }
            Spacer()
            Button("Fulfilled") { finish(as: .fulfilled) }
                .disabled(count < 1)
            Spacer()
            Button("Dismiss") { finish(as: .dismissed) }
                .disabled(count < 1)
            Spacer()
            Button("More", action: onMore)
                .disabled(count < 1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(SeddlyColors.accentText)
        .frame(minHeight: SeddlySize.target)
        .padding(.horizontal, SeddlySpacing.xl)
        .noticeBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(count) selected items")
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

private extension View {
    func noticeBackground() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: SeddlyRadius.medium))
            .overlay(RoundedRectangle(cornerRadius: SeddlyRadius.medium).strokeBorder(Color(.separator), lineWidth: 0.5))
    }
}
