import SwiftfulRouting
import SwiftUI

/// One call in the list: the peer's picture, their name and the time, under them the direction, audio or video, the
/// outcome (red when missed or failed) and how long it lasted; the call again button at the trailing edge. The row
/// opens the peer's card; a swipe from the trailing edge deletes the call from the list.
struct CallHistoryRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    let avatars: AvatarService
    @ObservedObject var viewModel: CallsListViewModel

    let item: CallHistoryListItem
    let isActive: Bool
    var isLast = false
    let swipeEdge: KitSwipe.Edge?
    let onSwipeOpenChange: (KitSwipe.Edge?) -> Void
    let onVisible: () -> Void

    @State private var isVisible = false
    @State private var isCalling = false

    var body: some View {
        KitSwipeRow(
            leading: [],
            trailing: [
                KitSwipeAction(id: "delete", title: String(localized: .callsListActionDelete), systemImage: "trash", tint: SharedStyle.Colors.Status.red, removesRow: true) {
                    Task { await viewModel.hide(item) }
                }
            ],
            openEdge: swipeEdge,
            onOpenChange: onSwipeOpenChange
        ) {
            HStack(spacing: 0) {
                Button {
                    if swipeEdge != nil {
                        withAnimation(KitSwipe.settle) { onSwipeOpenChange(nil) }
                    } else {
                        openContact()
                    }
                } label: {
                    content
                }
                .buttonStyle(KitRowButtonStyle())
                KitBarButton(
                    systemImage: item.call.video ? "video" : "phone",
                    label: String(localized: "CallsList.action.callAgain", defaultValue: "Call again"),
                    action: callAgain
                )
                .disabled(isCalling || (env.calls?.hasLiveCall ?? false))
                .padding(.trailing, SharedStyle.Space.x8)
            }
            .background(SharedStyle.Colors.Background.light)
            .overlay(alignment: .bottom) {
                if !isLast {
                    KitRowSeparator(leadingInset: SharedStyle.Space.x16 + SharedStyle.Fonts.element(SharedListRowIconSize.medium.size) + SharedStyle.Space.x12)
                }
            }
        }
        .accessibilityActions {
            Button(String(localized: .callsListActionDelete)) {
                Task { await viewModel.hide(item) }
            }
        }
        .onScrollVisibilityChange { visible in
            isVisible = visible
            guard visible, isActive else { return }
            becameVisible()
        }
        .onChange(of: isActive) { _, active in
            guard active, isVisible else { return }
            becameVisible()
        }
    }

    private var content: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            KitAvatar(avatars: avatars, jid: item.peer, account: item.owner, size: .medium, name: item.displayName)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                    Text(item.displayName)
                        .font(SharedStyle.Fonts.rowTitle)
                        .foregroundStyle(outcomeIsBad && item.entry.direction == .incoming ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(item.date.formatted(date: .omitted, time: .shortened))
                        .font(SharedStyle.Fonts.rowDate)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                details
            }
        }
        .padding(.leading, SharedStyle.Space.x16)
        .padding(.trailing, SharedStyle.Space.x4)
        .padding(.vertical, SharedStyle.Space.x8)
        .frame(minHeight: SharedStyle.Size.hitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// ↙ Audio · Missed · 2:05
    private var details: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: item.entry.direction == .incoming ? "arrow.down.left" : "arrow.up.right")
                .accessibilityLabel(item.entry.direction == .incoming ? String(localized: .callsListDirectionIncoming) : String(localized: .callsListDirectionOutgoing))
            Text(item.call.video ? String(localized: .callsListMediaVideo) : String(localized: .callsListMediaAudio))
            Text(verbatim: "·")
                .accessibilityHidden(true)
            Text(outcomeLabel)
                .foregroundStyle(outcomeIsBad ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
            if let durationText {
                Text(verbatim: "·")
                    .accessibilityHidden(true)
                Text(durationText)
                    .monospacedDigit()
            }
        }
        .font(SharedStyle.Fonts.rowPreview)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .lineLimit(1)
    }

    private func becameVisible() {
        onVisible()
        Task { await avatars.request(item.peer, account: item.owner) }
    }

    private func callAgain() {
        guard !isCalling else { return }
        isCalling = true
        Task {
            defer { isCalling = false }
            if let notice = await viewModel.callAgain(item) {
                router.showStatusToast(.warning(title: notice))
            }
        }
    }

    private var outcomeIsBad: Bool {
        item.call.state == .missed || item.call.state == .failed
    }

    private var outcomeLabel: String {
        switch item.call.state {
        case .ended: String(localized: .callsListOutcomeCompleted)
        case .missed: String(localized: .callsListOutcomeMissed)
        case .declined: String(localized: .callsListOutcomeDeclined)
        case .unanswered: String(localized: .callsListOutcomeNoAnswer)
        case .failed: String(localized: .callsListOutcomeFailed)
        case .otherDevice: String(localized: .callsListOutcomeAnsweredElsewhere)
        }
    }

    private var durationText: String? {
        guard item.call.state == .ended, item.call.durationMilliseconds > 0 else { return nil }
        let duration = item.call.durationMilliseconds / 1000
        let hours = duration / 3600
        let minutes = duration % 3600 / 60
        let seconds = duration % 60
        if hours > 0 {
            return String(format: "%lld:%02lld:%02lld", hours, minutes, seconds)
        }
        return String(format: "%02lld:%02lld", minutes, seconds)
    }

    private func openContact() {
        router.showModal {
            ContactInfoScreen(viewModel: ContactInfoViewModel(appEnv: env, owner: item.owner, peerJID: item.peer))
        }
    }
}
