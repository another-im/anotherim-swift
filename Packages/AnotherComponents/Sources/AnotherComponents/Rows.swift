import AnotherDesign
import SwiftUI

/// A list row for a person or a room: avatar, name, a line under it, and
/// whatever the screen puts at the end (a role, a check, buttons, a time).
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
            if let avatar {
                AvatarView(avatar, size: AvatarSize.list)
            }
            VStack(alignment: .leading, spacing: 2) {
                title.font(.listTitle).lineLimit(1)
                subtitle?.font(.listPreview).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

public extension PeerRow where Trailing == EmptyView {
    init(_ title: Text, subtitle: Text? = nil, avatar: Avatar? = nil) {
        self.init(title, subtitle: subtitle, avatar: avatar) { EmptyView() }
    }
}

/// The check at the end of a row that can be picked.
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
            Button(role: .destructive, action: onDecline) { decline }.buttonStyle(.bordered)
            Button(action: onAccept) { accept }.buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .tint(.accent)
        .fixedSize()
    }
}
