import SwiftUI

/// The field on the bar while the chat is searched, its Cancel beside it;
/// Return steps to the older hit, Shift+Return to the newer.
struct ChatSearchField: View {
    @ObservedObject var search: ChatSearchModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                TextField(String(localized: "Chat.search.placeholder", defaultValue: "Search this chat"), text: $search.query)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isFocused)
                    .onSubmit(search.submit)
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        search.newer()
                        return .handled
                    }
                    .accessibilityIdentifier("chat.search.field")
                if !search.query.isEmpty {
                    Button {
                        search.query = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Search.clear", defaultValue: "Clear search"))
                }
            }
            .font(SharedStyle.Fonts.body)
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.vertical, SharedStyle.Space.x6)
            .frame(minHeight: SharedStyle.SearchBar.fieldHeight)
            .background(Color(.tertiarySystemFill), in: Capsule())

            KitBarTextButton(title: String(localized: .globalCancel), action: search.close)
                .accessibilityIdentifier("chat.search.cancel")
        }
        .onAppear { isFocused = true }
        .onChange(of: search.focusRequest) { isFocused = true }
    }
}

/// In the composer's place, on its bar, while the chat is searched: which hit of how many.
struct ChatSearchPanel: View {
    @ObservedObject var search: ChatSearchModel

    var body: some View {
        HStack {
            if search.isSearching, search.index < 0 {
                ProgressView()
                    .controlSize(.small)
            } else if let position = search.position {
                Text(position)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .monospacedDigit()
                    .accessibilityIdentifier("chat.search.position")
            }
            Spacer(minLength: 0)
            if search.remoteAvailable {
                serverToggle
            }
        }
        .frame(minHeight: SharedStyle.Composer.searchHeight)
    }

    private var serverToggle: some View {
        let isOn = search.server
        return Button(action: search.toggleServer) {
            Text(String(localized: "Chat.search.server", defaultValue: "Server"))
                .font(SharedStyle.Fonts.subheadline.weight(.medium))
                .foregroundStyle(isOn ? SharedStyle.Colors.Text.white : SharedStyle.Colors.Text.main)
                .padding(SharedStyle.Label.chip)
                .background {
                    Capsule()
                        .fill(isOn ? AnyShapeStyle(SharedStyle.Colors.Elements.activeFill) : AnyShapeStyle(.fill.tertiary))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: SharedStyle.Motion.standard), value: isOn)
        .accessibilityHint(String(localized: "Chat.search.server.hint", defaultValue: "Also search the server's archive"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("chat.search.server")
    }
}

/// While the chat is searched, in the jump button's place: the older hit above, the newer below. It watches
/// the search itself, so a typed letter or a new hit redraws these two buttons, not the chat.
struct ChatSearchSteps: View {
    @ObservedObject var search: ChatSearchModel

    var body: some View {
        if search.hasSearched, !search.hits.isEmpty {
            VStack(spacing: SharedStyle.Space.x12) {
                KitFloatingButton(systemImage: "chevron.up", label: String(localized: "Chat.search.older", defaultValue: "Previous result"), action: search.older)
                    .disabled(!search.hasOlder)
                    .opacity(search.hasOlder ? 1 : SharedStyle.Dim.muted)
                    .accessibilityIdentifier("chat.search.older")
                KitFloatingButton(systemImage: "chevron.down", label: String(localized: "Chat.search.newer", defaultValue: "Next result"), action: search.newer)
                    .disabled(!search.hasNewer)
                    .opacity(search.hasNewer ? 1 : SharedStyle.Dim.muted)
                    .accessibilityIdentifier("chat.search.newer")
            }
        }
    }
}
