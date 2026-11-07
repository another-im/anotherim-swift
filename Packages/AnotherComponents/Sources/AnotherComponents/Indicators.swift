import AnotherDesign
import AnotherFormat
import SwiftUI

/// Unread count and a mention; dimmed when
/// muted (the accent is grey in the dark theme, so grey alone would not show it).
public struct UnreadBadge: View {
    let unread: Int
    let mention: Bool
    let muted: Bool

    public init(count: Int, mention: Bool = false, muted: Bool = false) {
        (self.unread, self.mention, self.muted) = (count, mention, muted)
    }

    public var body: some View {
        HStack(spacing: Space.tight) {
            if mention { badge(Text(verbatim: "@")) }
            if unread > 0 { badge(Text(verbatim: badgeText(unread))) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mention ? Text("Mentioned, \(unread) unread", bundle: .module) : Text("\(unread) unread", bundle: .module))
    }

    private var fill: AnyShapeStyle { muted ? AnyShapeStyle(.fill) : AnyShapeStyle(.accent) }

    private func badge(_ text: Text) -> some View {
        text.font(.badge).monospacedDigit()
            .foregroundStyle(muted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.onAccent))
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(fill, in: .capsule)
    }
}

/// Where an outgoing message is: a clock (not a spinner: a message queued
/// for hours would animate as long, and UI tests never see the app idle),
/// one ticked circle, two, two filled once read (a shape, not only a shade: the accent is grey in the
/// dark theme), a red mark when it failed. In the bubble's ink, which the
/// footer sets; sent and delivered dimmed.
public struct DeliveryTicks: View {
    let delivery: Delivery

    public init(_ delivery: Delivery) {
        self.delivery = delivery
    }

    public var body: some View {
        Group {
            switch delivery {
            case .sending: Image(systemName: "clock").opacity(0.7)
            case .sent: ticks(1, filled: false).opacity(0.7)
            case .delivered: ticks(2, filled: false).opacity(0.7)
            case .read: ticks(2, filled: true)
            case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.negative)
            }
        }
        .font(.messageMeta)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func ticks(_ count: Int, filled: Bool) -> some View {
        HStack(spacing: -4) {
            ForEach(0..<count, id: \.self) { _ in Image(systemName: filled ? "checkmark.circle.fill" : "checkmark.circle") }
        }
    }

    private var label: Text {
        switch delivery {
        case .sending: Text("Sending", bundle: .module)
        case .sent: Text("Sent", bundle: .module)
        case .delivered: Text("Delivered", bundle: .module)
        case .read: Text("Read", bundle: .module)
        case .failed: Text("Not sent", bundle: .module)
        }
    }
}

/// Someone is typing.
public struct TypingDots: View {
    public init() {}

    public var body: some View {
        Image(systemName: "ellipsis")
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
            .accessibilityLabel(Text("Typing", bundle: .module))
    }
}
