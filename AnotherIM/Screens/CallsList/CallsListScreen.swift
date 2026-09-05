import Foundation
import SwiftUI

struct CallsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: CallsListViewModel

    private let isActive: Bool

    init(viewModel: CallsListViewModel, isActive: Bool) {
        self.viewModel = viewModel
        self.isActive = isActive
    }

    var body: some View {
        content
            .sharedTopBar(
                title: String(localized: .tabsNameCalls),
                subtitle: viewModel.loadError == nil
                    ? nil
                    : String(localized: .callsListErrorRefreshFailed)
            )
            .background(SharedStyle.Colors.Background.light)
    }
}

private extension CallsListScreen {
    @ViewBuilder var content: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.items.isEmpty, viewModel.loadError != nil {
            unavailableView(
                title: String(localized: .globalError),
                subtitle: String(localized: .callsListErrorRefreshFailed),
                systemImage: "exclamationmark.triangle",
                showsRetry: true
            )
        } else if viewModel.items.isEmpty {
            unavailableView(
                title: String(localized: .callsListEmptyTitle),
                subtitle: String(localized: .callsListEmptySubtitle),
                systemImage: "phone",
                showsRetry: false
            )
        } else {
            callsList
        }
    }

    var callsList: some View {
        List {
            ForEach(daySections) { section in
                SharedSectionTitle(text: sectionTitle(for: section.day))
                    .accessibilityAddTraits(.isHeader)

                ForEach(section.items) { item in
                    CallHistoryRow(
                        avatars: env.avatars,
                        item: item,
                        isActive: isActive,
                        onVisible: {
                            handleVisible(item)
                        }
                    )
                    .listRowInsets(.zero)
                    .listRowBackground(SharedStyle.Colors.Background.light)
                    .listRowSeparatorTint(SharedStyle.Colors.Shape.separator)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            Task {
                                await viewModel.hide(item)
                            }
                        } label: {
                            Label(String(localized: .callsListActionDelete), systemImage: "trash")
                        }
                    }
                }
            }

            if viewModel.isLoadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(SharedStyle.Colors.Background.light)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            guard isActive else { return }
            await viewModel.refresh()
        }
    }

    func handleVisible(_ item: CallHistoryListItem) {
        Task {
            if item.call.outcome == .missed, !item.call.seen {
                await viewModel.markSeen(item)
            }

            if item.id == viewModel.items.last?.id {
                await viewModel.loadMore()
            }
        }
    }

    func unavailableView(
        title: String,
        subtitle: String,
        systemImage: String,
        showsRetry: Bool
    ) -> some View {
        ScrollView {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(subtitle)
            } actions: {
                if showsRetry {
                    Button(String(localized: .globalRetry)) {
                        Task {
                            await viewModel.refresh()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .containerRelativeFrame([.horizontal, .vertical])
        }
        .refreshable {
            guard isActive else { return }
            await viewModel.refresh()
        }
    }

    var daySections: [CallHistoryDaySection] {
        let calendar = Calendar.autoupdatingCurrent
        let grouped = Dictionary(grouping: viewModel.items) { item in
            calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(item.call.startedAt)))
        }

        return grouped
            .map { CallHistoryDaySection(day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }

    func sectionTitle(for day: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(day) {
            return String(localized: .callsListSectionToday)
        }
        if calendar.isDateInYesterday(day) {
            return String(localized: .callsListSectionYesterday)
        }
        return day.formatted(date: .abbreviated, time: .omitted)
    }
}

private struct CallHistoryDaySection: Identifiable {
    let day: Date
    let items: [CallHistoryListItem]

    var id: Date {
        day
    }
}

private struct CallHistoryRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @ObservedObject var avatars: AvatarService

    let item: CallHistoryListItem
    let isActive: Bool
    let onVisible: () -> Void

    @State private var isVisible = false

    var body: some View {
        Button(action: openContact) {
            HStack(spacing: SharedStyle.Spacing.default) {
                SharedAvatarView(
                    iconType: avatars.iconType(for: item.call.peerJID, account: item.owner),
                    iconSize: .medium
                )

                VStack(alignment: .leading, spacing: SharedStyle.Spacing.medium) {
                    HStack(spacing: SharedStyle.Spacing.small) {
                        Text(item.displayName)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .font(SharedStyle.Fonts.title2semibold)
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
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Spacing.default)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        let hourCount = duration / 3_600
        let minuteCount = duration % 3_600 / 60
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
