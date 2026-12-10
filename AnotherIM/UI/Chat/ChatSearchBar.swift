import SwiftUI

/// The chat searched (style guide 4в22): in the bar the field and Cancel, where the composer was which hit of how
/// many and "Server" where the archive can search, and over the list the steps to the older and the newer hit.
/// Return steps to the older hit, Shift+Return to the newer.
struct ChatSearchField: View {
    @ObservedObject var search: ChatSearchModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            KitSearchField(
                prompt: String(localized: "Chat.search.placeholder", defaultValue: "Search this chat"),
                text: $search.query,
                focusRequests: search.focusRequest,
                onSubmit: search.submit,
                onShiftSubmit: search.newer
            )
            .accessibilityIdentifier("chat.search.field")
            Button(String(localized: .globalCancel), action: search.close)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .buttonStyle(.plain)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .accessibilityIdentifier("chat.search.cancel")
        }
        .frame(maxWidth: .infinity)
    }
}

/// In the composer's place while the chat is searched: which hit of how many, "Server" where the archive can
/// search.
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
        .padding(.horizontal, SharedStyle.Space.x8)
        .frame(minHeight: SharedStyle.Composer.searchHeight)
    }

    private var serverToggle: some View {
        let isOn = search.server
        return Button(action: search.toggleServer) {
            Text(String(localized: "Chat.search.server", defaultValue: "Server"))
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(SharedStyle.Colors.Text.main))
                .padding(SharedStyle.Label.chip)
                .background(isOn ? AnyShapeStyle(SharedStyle.Colors.Elements.activeFill) : AnyShapeStyle(.fill.tertiary), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.18), value: isOn)
        .accessibilityHint(String(localized: "Chat.search.server.hint", defaultValue: "Also search the server's archive"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("chat.search.server")
    }
}

/// Over the list while hits are found: the older hit above, the newer below, a step with nowhere to go dimmed.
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
            .transition(.scale.combined(with: .opacity))
        }
    }
}
