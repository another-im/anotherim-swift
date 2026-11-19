import Foundation
import SwiftUI

struct CallsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: CallsListViewModel
    @Environment(\.listTopRequests) private var listTopRequests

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
            .onChange(of: isActive, initial: true) { _, active in
                guard active else { return }
                viewModel.markAllSeen()
            }
            .onChange(of: viewModel.items) { _, _ in
                guard isActive else { return }
                viewModel.markAllSeen()
            }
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
        ScrollViewReader { proxy in
            calls
                .onChange(of: listTopRequests) {
                    guard let first = daySections.first else { return }
                    withAnimation { proxy.scrollTo(first.id, anchor: .top) }
                }
        }
    }

    var calls: some View {
        List {
            ForEach(daySections) { section in
                SharedSectionTitle(text: sectionTitle(for: section.day))
                    .accessibilityAddTraits(.isHeader)
                    .id(section.id)

                ForEach(section.items) { item in
                    CallHistoryRow(
                        avatars: env.avatars,
                        viewModel: viewModel,
                        item: item,
                        isActive: isActive,
                        onVisible: {
                            handleVisible(item)
                        }
                    )
                    .listRowInsets(.zero)
                    .listRowBackground(SharedStyle.Colors.Background.light)
                    .listRowSeparator(.hidden)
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
        guard item.id == viewModel.items.last?.id else { return }
        Task {
            await viewModel.loadMore()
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
            calendar.startOfDay(for: item.date)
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
