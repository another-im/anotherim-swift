import SwiftfulRouting
import SwiftUI

/// The calls on the kit: the own bar with the title (and a line while the list could not be refreshed), the calls by
/// day under their headings, newest first, each with its swipe to delete; the next page comes by itself at the foot,
/// a pull refreshes. The tab tapped again sends the list to the top. Missed calls count as seen while the tab is open.
struct CallsListScreen: View {
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.listTopRequests) private var listTopRequests
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: CallsListViewModel
    @State private var swipedRow: KitSwipe.Open?

    private let isActive: Bool
    private static let topID = "calls.top"

    init(viewModel: CallsListViewModel, isActive: Bool) {
        self.viewModel = viewModel
        self.isActive = isActive
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear
                    .frame(height: 0)
                    .id(Self.topID)
                content
            }
            .onScrollPhaseChange { _, phase in
                if phase != .idle, swipedRow != nil {
                    withAnimation(KitSwipe.settle) { swipedRow = nil }
                }
            }
            .refreshable {
                guard isActive else { return }
                await viewModel.refresh()
            }
            .onChange(of: listTopRequests) {
                withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .kitBar(
            background: isWideWindow ? .color(SharedStyle.Colors.Background.light) : .bar,
            titleLeads: isWideWindow,
            title: {
                KitBarTitle(
                    title: String(localized: .tabsNameCalls),
                    subtitle: viewModel.loadError == nil ? nil : String(localized: .callsListErrorRefreshFailed)
                )
            }
        )
        .onChange(of: isActive, initial: true) { _, active in
            guard active else { return }
            viewModel.markAllSeen()
        }
        .onChange(of: viewModel.items) { _, _ in
            guard isActive else { return }
            viewModel.markAllSeen()
        }
    }

    @ViewBuilder
    private var content: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.items.isEmpty, viewModel.loadError != nil {
            KitEmptyState(
                title: String(localized: .globalError),
                systemImage: "exclamationmark.triangle",
                message: String(localized: .callsListErrorRefreshFailed)
            ) {
                Button(String(localized: .globalRetry)) {
                    Task { await viewModel.refresh() }
                }
                .buttonStyle(.kitPrimary)
                .fixedSize()
            }
            .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.items.isEmpty {
            KitEmptyState(
                title: String(localized: .callsListEmptyTitle),
                systemImage: "phone",
                message: String(localized: .callsListEmptySubtitle)
            )
            .containerRelativeFrame([.horizontal, .vertical])
        } else {
            rows
        }
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(daySections) { section in
                KitSectionTitle(text: Self.title(of: section.day))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, SharedStyle.Space.x16)
                    .padding(.top, SharedStyle.Space.x16)
                    .padding(.bottom, SharedStyle.Space.x4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(section.items) { item in
                    CallHistoryRow(
                        avatars: env.avatars,
                        viewModel: viewModel,
                        item: item,
                        isActive: isActive,
                        isLast: item.id == section.items.last?.id,
                        swipeEdge: swipedRow?.rowID == Self.rowID(item) ? swipedRow?.edge : nil,
                        onSwipeOpenChange: { edge in
                            swipedRow = edge.map { KitSwipe.Open(rowID: Self.rowID(item), edge: $0) }
                        },
                        onVisible: { loadMoreIfLast(item) }
                    )
                }
            }
            if viewModel.isLoadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, SharedStyle.Space.x16)
            }
        }
    }

    private static func rowID(_ item: CallHistoryListItem) -> String {
        "\(item.id.owner.rawValue) \(item.id.timestamp)"
    }

    private func loadMoreIfLast(_ item: CallHistoryListItem) {
        guard item.id == viewModel.items.last?.id else { return }
        Task { await viewModel.loadMore() }
    }

    private var daySections: [CallHistoryDaySection] {
        let calendar = Calendar.autoupdatingCurrent
        return Dictionary(grouping: viewModel.items) { calendar.startOfDay(for: $0.date) }
            .map { CallHistoryDaySection(day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }

    static func title(of day: Date) -> String {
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

    var id: Date { day }
}
