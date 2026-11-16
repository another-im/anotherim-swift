import Foundation
import SwiftfulRouting
import SwiftUI

struct CallHistoryRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @ObservedObject var avatars: AvatarService
    @ObservedObject var viewModel: CallsListViewModel

    let item: CallHistoryListItem
    let isActive: Bool
    let onVisible: () -> Void

    @State private var isVisible = false
    @State private var isCalling = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SharedStyle.Spacing.default) {
                Button(action: openContact) {
                    HStack(spacing: SharedStyle.Spacing.default) {
                        SharedAvatarView(
                            iconType: avatars.iconType(for: item.peer, account: item.owner),
                            iconSize: .medium,
                            letterSource: item.displayName
                        )

                        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                            HStack(spacing: SharedStyle.Spacing.small) {
                                Text(item.displayName)
                                    .foregroundStyle(SharedStyle.Colors.Text.main)
                                    .font(SharedStyle.Fonts.body2)
                                    .lineLimit(1)

                                Spacer()

                                Text(item.date.formatted(date: .omitted, time: .shortened))
                                    .font(SharedStyle.Fonts.body4)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }

                            HStack(spacing: SharedStyle.Spacing.medium) {
                                Image(systemName: directionIcon)
                                    .accessibilityLabel(directionLabel)

                                Image(systemName: mediaIcon)
                                    .accessibilityLabel(mediaLabel)

                                Text(mediaLabel)

                                Text("·")
                                    .accessibilityHidden(true)

                                Text(outcomeLabel)
                                    .foregroundStyle(outcomeColor)

                                if let durationText {
                                    Text("·")
                                        .accessibilityHidden(true)

                                    Text(durationText)
                                }

                                Spacer()
                            }
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: callAgain) {
                    Image(systemName: item.call.video ? "video.fill" : "phone.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .background(SharedStyle.Colors.Background.dark)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCalling || (env.calls?.hasLiveCall ?? false))
                .accessibilityLabel(String(localized: "CallsList.action.callAgain", defaultValue: "Call again"))
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Padding.small)

            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .foregroundStyle(SharedStyle.Colors.Background.dark)
        }
        .background(SharedStyle.Colors.Background.light)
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

    private func becameVisible() {
        onVisible()
        Task {
            await avatars.request(item.peer, account: item.owner)
        }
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

    private var directionIcon: String {
        switch item.entry.direction {
        case .incoming:
            "arrow.down.left"

        case .outgoing:
            "arrow.up.right"
        }
    }

    private var directionLabel: String {
        switch item.entry.direction {
        case .incoming:
            String(localized: .callsListDirectionIncoming)

        case .outgoing:
            String(localized: .callsListDirectionOutgoing)
        }
    }

    private var mediaIcon: String {
        item.call.video ? "video.fill" : "phone.fill"
    }

    private var mediaLabel: String {
        item.call.video ? String(localized: .callsListMediaVideo) : String(localized: .callsListMediaAudio)
    }

    private var outcomeLabel: String {
        switch item.call.state {
        case .ended:
            String(localized: .callsListOutcomeCompleted)

        case .missed:
            String(localized: .callsListOutcomeMissed)

        case .declined:
            String(localized: .callsListOutcomeDeclined)

        case .unanswered:
            String(localized: .callsListOutcomeNoAnswer)

        case .failed:
            String(localized: .callsListOutcomeFailed)

        case .otherDevice:
            String(localized: .callsListOutcomeAnsweredElsewhere)
        }
    }

    private var outcomeColor: Color {
        switch item.call.state {
        case .missed, .failed:
            SharedStyle.Colors.Status.red

        default:
            SharedStyle.Colors.Text.sub
        }
    }

    private var durationText: String? {
        guard item.call.state == .ended, item.call.durationMilliseconds > 0 else { return nil }

        let duration = item.call.durationMilliseconds / 1000
        let hourCount = duration / 3600
        let minuteCount = duration % 3600 / 60
        let secondCount = duration % 60

        if hourCount > 0 {
            return String(format: "%lld:%02lld:%02lld", hourCount, minuteCount, secondCount)
        }
        return String(format: "%lld:%02lld", minuteCount, secondCount)
    }

    private func openContact() {
        router.showModal {
            ContactInfoScreen(viewModel: ContactInfoViewModel(
                appEnv: env,
                owner: item.owner,
                peerJID: item.peer
            ))
        }
    }
}
