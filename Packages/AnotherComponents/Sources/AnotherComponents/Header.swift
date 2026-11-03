import AnotherDesign
import SwiftUI

/// Who a screen is about: compact in a toolbar (a chat, a call), large atop a
/// profile (details, settings). The address can be selected and copied.
public struct PeerHeader: View {
    public enum Size: Sendable { case compact, large }

    let avatar: Avatar
    let title: Text
    let subtitle: Text?
    let size: Size

    public init(_ title: Text, subtitle: Text? = nil, avatar: Avatar, size: Size) {
        (self.title, self.subtitle, self.avatar, self.size) = (title, subtitle, avatar, size)
    }

    public var body: some View {
        switch size {
        case .compact:
            HStack(spacing: Space.small) {
                AvatarView(avatar, size: AvatarSize.small)
                VStack(alignment: .leading, spacing: 0) {
                    title.font(.headline).lineLimit(1)
                    subtitle?.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)

        case .large:
            VStack(spacing: Space.small) {
                AvatarView(avatar, size: AvatarSize.profile)
                title.font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                subtitle?.font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// An action as a tile (a profile's row of Message · Call · Mute) or a round
/// glass button (a call's controls); `isOn` for a toggle such as mute.
public struct ActionButton: View {
    public enum Style: Sendable { case tile, circle }

    let title: Text
    let systemImage: String
    let role: ButtonRole?
    let style: Style
    let isOn: Bool
    let action: () -> Void

    public init(
        _ title: Text, systemImage: String, role: ButtonRole? = nil, style: Style = .tile,
        isOn: Bool = false, action: @escaping () -> Void
    ) {
        (self.title, self.systemImage, self.role, self.style, self.isOn, self.action) = (title, systemImage, role, style, isOn, action)
    }

    public var body: some View {
        Button(role: role, action: action) {
            switch style {
            case .tile:
                TileLabel(title: title, systemImage: systemImage, role: role)

            case .circle:
                VStack(spacing: Space.small) {
                    circle
                    // A row of them fits a phone at any text size: the
                    // label wraps and shrinks under its circle, never wider.
                    title.font(.caption).foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(width: Self.circleLabelWidth)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A circle button's width with its label: four in a row fit the
    /// narrowest phone.
    public static let circleLabelWidth: CGFloat = 72

    @ViewBuilder private var circle: some View {
        let glyph = Image(systemName: systemImage).font(.title2).frame(width: 64, height: 64)
        if role == .destructive {
            glyph.foregroundStyle(.white).background(.negative, in: .circle)
        } else if isOn {
            glyph.foregroundStyle(.background).background(.primary, in: .circle)
        } else {
            glyph.foregroundStyle(.primary).anotherGlass(in: .circle, interactive: true)
        }
    }
}

/// A tile that opens a menu, beside `ActionButton` tiles (a profile's Mute).
public struct ActionMenu<Items: View>: View {
    let title: Text
    let systemImage: String
    let items: Items

    public init(_ title: Text, systemImage: String, @ViewBuilder items: () -> Items) {
        (self.title, self.systemImage, self.items) = (title, systemImage, items())
    }

    public var body: some View {
        Menu { items } label: { TileLabel(title: title, systemImage: systemImage, role: nil) }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
    }
}

private struct TileLabel: View {
    let title: Text
    let systemImage: String
    let role: ButtonRole?

    var body: some View {
        VStack(spacing: Space.tight) {
            Image(systemName: systemImage).font(.title3).frame(height: 24)
            // Four in a narrow inspector: a long word shrinks, not wraps.
            title.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, Space.tight)
        .foregroundStyle(role == .destructive ? AnyShapeStyle(.negative) : AnyShapeStyle(.accent))
        // Shares a row evenly, but a tile alone is not a bar across the page.
        .frame(maxWidth: 120, minHeight: 56)
        .background(Self.fill, in: .rect(cornerRadius: 12))
        .frame(maxWidth: .infinity)
    }

    /// A phone's tiles are cells on the grouped page, as the messengers draw
    /// them; the Mac's grouped form has no such colour, the fill reads there.
    private static var fill: AnyShapeStyle {
        #if os(iOS)
        AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
        #else
        AnyShapeStyle(.fill.tertiary)
        #endif
    }
}
