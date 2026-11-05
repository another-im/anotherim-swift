import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import CallsCore
import SwiftUI

/// The calls log: by day, the newest first; a missed or failed call in red
/// (the only red); the call button at a row's end calls back with the same
/// media, not while a call is under way; a swipe deletes. A chosen row is `selection`; the shell opens its
/// chat. The filter (All | Missed) heads the list on a phone and sits in the
/// toolbar on the Mac, as the chat list's. New Call (the toolbar's, and the
/// empty log's) calls anyone in the rosters.
public struct CallsLogView: View {
    let model: CallsLogModel
    @Binding var selection: CallItem?
    @State private var isComposing = false

    public init(model: CallsLogModel, selection: Binding<CallItem?>) {
        self.model = model
        _selection = selection
    }

    public var body: some View {
        @Bindable var model = model
        List(selection: $selection) {
            #if os(iOS)
            if !isBlank {
                Section {
                    filterChips.listRowSeparator(.hidden)
                }
            }
            #endif
            ForEach(model.days) { day in
                Section {
                    ForEach(day.items) { item in
                        CallRow(item: item, canCall: !model.isCallLive) { model.callBack(item) }
                            .tag(item)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { Task { await model.delete(item) } } label: {
                                    Label { Text("Delete", bundle: .module) } icon: { Image(systemName: "trash") }
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) { Task { await model.delete(item) } } label: {
                                    Label { Text("Delete", bundle: .module) } icon: { Image(systemName: "trash") }
                                }
                            }
                            .onAppear {
                                // The last row shown, not read: the Missed filter may hide the read ones.
                                if item.id == model.lastShown?.id { Task { await model.loadMore() } }
                            }
                    }
                } header: {
                    Text(verbatim: TimeText(calendar: model.calendar).dayLabel(day.day))
                }
            }
            if model.isLoadingMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            #if os(macOS)
            ToolbarItem { filterPicker.pickerStyle(.menu) }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Button { isComposing = true } label: {
                    Label { Text("New Call", bundle: .module) } icon: { Image(systemName: "phone.badge.plus") }
                }
                .accessibilityIdentifier("calls.new")
            }
        }
        #if os(iOS)
        // As the chat list and the Phone app: rows, not cards.
        .listStyle(.plain)
        #endif
        .overlay { emptyState }
        #if os(iOS)
        // An empty log over the pattern; a filled one on the system's background.
        .scrollContentBackground(isBlank ? .hidden : .automatic)
        .background { if isBlank { WallpaperBackground(.pattern).ignoresSafeArea() } }
        #endif
        .sheet(isPresented: $isComposing) {
            NewCallView(model: NewCallModel(client: model.client), canCall: !model.isCallLive)
        }
        .refreshable { await model.reload() }
        .navigationTitle(Text("Calls", bundle: .module))
        .accessibilityIdentifier("calls.list")
        .task { await model.follow() }
        .onChange(of: model.filter) { Task { await model.fill() } }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }

    #if os(iOS)
    /// Nothing logged at all: no filter to choose, the pattern behind.
    private var isBlank: Bool {
        model.isLoaded && model.items.isEmpty
    }

    private var filterChips: some View {
        @Bindable var model = model
        return FilterChips(selection: $model.filter, options: [
            .init(.all, Text("All", bundle: .module), id: "calls.filter.all"),
            .init(.missed, Text("Missed", bundle: .module), id: "calls.filter.missed")
        ])
    }
    #else
    private var filterPicker: some View {
        @Bindable var model = model
        return Picker(selection: $model.filter) {
            Text("All", bundle: .module).tag(CallsLogModel.Filter.all)
            Text("Missed", bundle: .module).tag(CallsLogModel.Filter.missed)
        } label: {
            Label { Text("Show", bundle: .module) } icon: { Image(systemName: "line.3.horizontal.decrease.circle") }
        }
        .accessibilityIdentifier("calls.filter")
    }
    #endif

    @ViewBuilder
    private var emptyState: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.days.isEmpty {
            if model.filter == .missed {
                ContentUnavailableView { Label { Text("No missed calls", bundle: .module) } icon: { Image(systemName: "phone.arrow.down.left") } }
            } else {
                ContentUnavailableView {
                    Label { Text("No calls yet", bundle: .module) } icon: { Image(systemName: "phone") }
                } description: {
                    Text("Calls you make and receive appear here.", bundle: .module)
                } actions: {
                    Button { isComposing = true } label: { Text("Start a Call", bundle: .module) }
                        .prominentButton()
                        .accessibilityIdentifier("calls.empty.new")
                }
            }
        }
    }
}

/// A logged call: who, which way and how it went (red when missed or
/// failed), the time; the button at the end calls back (not during a call).
private struct CallRow: View {
    let item: CallItem
    let canCall: Bool
    let onCall: () -> Void

    var body: some View {
        HStack(spacing: Space.medium) {
            PeerRow(
                Text(verbatim: item.name),
                subtitle: subtitle,
                avatar: Avatar(name: item.name, jid: item.peer.jid, account: item.peer.account)
            ) {
                // The length under the time: in the subtitle it cut the outcome short.
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: TimeText().clock(item.date))
                    if let duration = item.log.durationText {
                        Text(verbatim: duration).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Button(action: onCall) {
                Image(systemName: item.log.video ? "video" : "phone")
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accentTint()
            .disabled(!canCall)
            .accessibilityLabel(item.log.video ? Text("Video call", bundle: .module) : Text("Audio call", bundle: .module))
            .accessibilityIdentifier("calls.callBack")
        }
        // A container: on a bare stack the id would be every child's, its buttons' too.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calls.row")
    }

    private var subtitle: Text {
        Text("\(Image(systemName: item.log.symbol)) \(item.log.title)", bundle: .module)
            .foregroundStyle(item.log.isAlarming ? AnyShapeStyle(.negative) : AnyShapeStyle(.secondary))
    }
}

#Preview("Calls") {
    NavigationStack {
        CallsLogView(model: CallsLogModel(client: .fixture()), selection: .constant(nil))
    }
}

#Preview("No calls") {
    NavigationStack {
        CallsLogView(model: CallsLogModel(client: .fixture(log: [])), selection: .constant(nil))
    }
}
