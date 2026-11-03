import AnotherDesign
import SwiftUI

/// A list row for a person or a room: avatar, name, a line under it, and
/// whatever the screen puts at the end (a role, a check, buttons, a time).
/// VoiceOver reads the avatar and the lines as one; the end stays apart, so
/// buttons there can be reached.
public struct PeerRow<Trailing: View>: View {
    let avatar: Avatar?
    let title: Text
    let subtitle: Text?
    let trailing: Trailing

    public init(_ title: Text, subtitle: Text? = nil, avatar: Avatar? = nil, @ViewBuilder trailing: () -> Trailing) {
        (self.title, self.subtitle, self.avatar, self.trailing) = (title, subtitle, avatar, trailing())
    }

    public var body: some View {
        HStack(spacing: Space.medium) {
            HStack(spacing: Space.medium) {
                if let avatar {
                    AvatarView(avatar, size: AvatarSize.list)
                }
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.listTitle).lineLimit(1)
                    subtitle?.font(.listPreview).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing
        }
    }
}

public extension PeerRow where Trailing == EmptyView {
    init(_ title: Text, subtitle: Text? = nil, avatar: Avatar? = nil) {
        self.init(title, subtitle: subtitle, avatar: avatar) { EmptyView() }
    }
}

/// The check at the end of a row that can be picked. Hidden from
/// VoiceOver: the row says it with `.accessibilityAddTraits(.isSelected)`.
public struct SelectionMark: View {
    let isSelected: Bool

    public init(_ isSelected: Bool) {
        self.isSelected = isSelected
    }

    public var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? AnyShapeStyle(.accent) : AnyShapeStyle(.tertiary))
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// A row's address under its title, or none when the title is that address already.
public func addressLine(_ address: String, under title: String) -> Text? {
    title.caseInsensitiveCompare(address) == .orderedSame ? nil : Text(verbatim: address)
}

/// Decline and accept, side by side: invitations, requests, incoming calls.
public struct DecisionButtons: View {
    let accept: Text
    let decline: Text
    let onAccept: () -> Void
    let onDecline: () -> Void

    public init(
        accept: Text? = nil, decline: Text? = nil,
        onAccept: @escaping () -> Void, onDecline: @escaping () -> Void
    ) {
        self.accept = accept ?? Text("Accept", bundle: .module)
        self.decline = decline ?? Text("Decline", bundle: .module)
        (self.onAccept, self.onDecline) = (onAccept, onDecline)
    }

    public var body: some View {
        HStack(spacing: Space.small) {
            // Not destructive (nothing is lost) and not in the accent: plain text on the grey fill.
            Button(action: onDecline) { decline }.buttonStyle(.bordered).tint(.secondary).foregroundStyle(.primary)
                .accessibilityIdentifier("decision.decline")
            Button(action: onAccept) { accept }.prominentButton()
                .accessibilityIdentifier("decision.accept")
        }
        // A finger's 44 points on a phone; the Mac's rows keep small controls.
        #if os(macOS)
        .controlSize(.small)
        #endif
        .tint(.accent)
        .fixedSize()
    }
}
