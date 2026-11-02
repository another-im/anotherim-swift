import AnotherFormat
import SwiftUI

/// The items of "Mute": anotherim-js's durations, a room's levels, and
/// unmute. For a `Menu`, a context menu or a swipe; the chat list, the
/// chat's header and its details use it.
public struct MuteMenu: View {
    let isMuted: Bool
    /// A room's level; nil for a 1:1.
    let level: NotifyLevel?
    let onMute: (MuteDuration) -> Void
    let onNotify: (NotifyLevel) -> Void
    /// The durations as items of their own, not under "Mute…": a menu that is all about muting.
    let inline: Bool

    public init(isMuted: Bool, level: NotifyLevel?, inline: Bool = false, onMute: @escaping (MuteDuration) -> Void, onNotify: @escaping (NotifyLevel) -> Void) {
        (self.isMuted, self.level, self.inline, self.onMute, self.onNotify) = (isMuted, level, inline, onMute, onNotify)
    }

    public var body: some View {
        if isMuted {
            Button { onNotify(level == nil ? .all : .mentions) } label: {
                Label { Text("Unmute", bundle: .module) } icon: { Image(systemName: "bell") }
            }
        } else if inline {
            Section { durations } header: { Text("Mute", bundle: .module) }
        } else {
            Menu { durations } label: {
                Label { Text("Mute…", bundle: .module) } icon: { Image(systemName: "bell.slash") }
            }
        }
        if let level, !isMuted {
            Picker(selection: Binding(get: { level }, set: { onNotify($0) })) {
                Text("Every message", bundle: .module).tag(NotifyLevel.all)
                Text("Mentions only", bundle: .module).tag(NotifyLevel.mentions)
            } label: {
                Label { Text("Notify", bundle: .module) } icon: { Image(systemName: "bell.badge") }
            }
        }
    }

    private var durations: some View {
        ForEach(MuteDuration.allCases, id: \.self) { duration in
            Button { onMute(duration) } label: { Text(title(duration), bundle: .module) }
        }
    }

    private func title(_ duration: MuteDuration) -> LocalizedStringKey {
        switch duration {
        case .hour: "For 1 hour"
        case .eightHours: "For 8 hours"
        case .day: "For 1 day"
        case .forever: "Until I turn it back on"
        }
    }
}
