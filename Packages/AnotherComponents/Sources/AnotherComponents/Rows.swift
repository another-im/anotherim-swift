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
    let accept: LocalizedStringKey
    let decline: LocalizedStringKey
    let onAccept: () -> Void
    let onDecline: () -> Void

    public init(
        accept: LocalizedStringKey = "Accept", decline: LocalizedStringKey = "Decline",
        onAccept: @escaping () -> Void, onDecline: @escaping () -> Void
    ) {
        (self.accept, self.decline, self.onAccept, self.onDecline) = (accept, decline, onAccept, onDecline)
    }

    public var body: some View {
        HStack(spacing: Space.small) {
            Button(decline, role: .destructive, action: onDecline).buttonStyle(.bordered)
            Button(accept, action: onAccept).buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .tint(.accent)
        .fixedSize()
    }
}
