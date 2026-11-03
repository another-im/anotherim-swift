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
/// toolbar on the Mac, as the chat list's.
public struct CallsLogView: View {
    let model: CallsLogModel
    @Binding var selection: CallItem?

    public init(model: CallsLogModel, selection: Binding<CallItem?>) {
        self.model = model
        _selection = selection
    }

    public var body: some View {
        @Bindable var model = model
        List(selection: $selection) {
            #if os(iOS)
            Section {
                filterPicker
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowSeparator(.hidden)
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
        #if os(macOS)
        .toolbar {
            ToolbarItem { filterPicker.pickerStyle(.menu) }
        }
        #else
        // As the chat list and the Phone app: rows, not cards.
        .listStyle(.plain)
        #endif
        .overlay { emptyState }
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
            .tint(.accent)
            .disabled(!canCall)
            .accessibilityLabel(item.log.video ? Text("Video call", bundle: .module) : Text("Audio call", bundle: .module))
            .accessibilityIdentifier("calls.callBack")
        }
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
