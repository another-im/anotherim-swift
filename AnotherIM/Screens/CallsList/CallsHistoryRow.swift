import Foundation
import SwiftUI

struct CallHistoryRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @ObservedObject var avatars: AvatarService

    let item: CallHistoryListItem
    let isActive: Bool
    let onVisible: () -> Void

    @State private var isVisible = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: openContact) {
                HStack(spacing: SharedStyle.Spacing.default) {
                    SharedAvatarView(
                        iconType: avatars.iconType(for: item.call.peerJID, account: item.owner),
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

                            Text(callDate.formatted(date: .omitted, time: .shortened))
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
                .padding(.horizontal, SharedStyle.Padding.default)
                .padding(.vertical, SharedStyle.Padding.small)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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
            await avatars.request(item.call.peerJID, account: item.owner)
        }
    }

    private var callDate: Date {
        Date(timeIntervalSince1970: TimeInterval(item.call.startedAt))
    }

    private var directionIcon: String {
        switch item.call.direction {
        case .incoming:
            return "arrow.down.left"

        case .outgoing:
            return "arrow.up.right"

        case .unknown:
            return "arrow.left.and.right"
        }
    }

    private var directionLabel: String {
        switch item.call.direction {
        case .incoming:
            return String(localized: .callsListDirectionIncoming)

        case .outgoing:
            return String(localized: .callsListDirectionOutgoing)

        case .unknown:
            return String(localized: .callsListDirectionUnknown)
        }
    }

    private var mediaIcon: String {
        if item.call.media.contains(.video) {
            return "video.fill"
        }
        if item.call.media.contains(.audio) {
            return "phone.fill"
        }
        return "phone"
    }

    private var mediaLabel: String {
        if item.call.media.contains(.video) {
            return String(localized: .callsListMediaVideo)
        }
        if item.call.media.contains(.audio) {
            return String(localized: .callsListMediaAudio)
        }
        return String(localized: .callsListMediaUnknown)
    }

    private var outcomeLabel: String {
        switch item.call.outcome {
        case .completed:
            return String(localized: .callsListOutcomeCompleted)

        case .missed:
            return String(localized: .callsListOutcomeMissed)

        case .declined:
            return String(localized: .callsListOutcomeDeclined)

        case .busy:
            return String(localized: .callsListOutcomeBusy)

        case .noAnswer:
            return String(localized: .callsListOutcomeNoAnswer)

        case .cancelled:
            return String(localized: .callsListOutcomeCancelled)

        case .failed:
            return String(localized: .callsListOutcomeFailed)

        case .answeredElsewhere:
            return String(localized: .callsListOutcomeAnsweredElsewhere)

        case .unknown:
            return String(localized: .callsListOutcomeUnknown)
        }
    }

    private var outcomeColor: Color {
        switch item.call.outcome {
        case .missed, .failed:
            return SharedStyle.Colors.Status.red

        default:
            return SharedStyle.Colors.Text.sub
        }
    }

    private var durationText: String? {
        guard
            item.call.outcome == .completed,
            let connectedAt = item.call.connectedAt,
            item.call.endedAt >= connectedAt
        else {
            return nil
        }

        let duration = item.call.endedAt - connectedAt
        let hourCount = duration / 3600
        let minuteCount = duration % 3600 / 60
        let secondCount = duration % 60

        if hourCount > 0 {
            return String(format: "%lld:%02lld:%02lld", hourCount, minuteCount, secondCount)
        }
        return String(format: "%lld:%02lld", minuteCount, secondCount)
    }

    private func openContact() {
        router.showScreen(.push) { _ in
            ContactInfoScreen(viewModel: ContactInfoViewModel(
                appEnv: env,
                owner: item.owner,
                peerJID: item.call.peerJID
            ))
        }
    }
}
