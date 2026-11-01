import AnotherDesign
import SwiftUI

/// A short line on glass in the middle of the transcript: a day, "New
/// messages", what happened in the room, a loading older page.
public struct Pill<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .font(.systemPill)
            .foregroundStyle(.systemMessageText)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Space.medium)
            .padding(.vertical, Space.tight + 1)
            .anotherGlass(in: .capsule)
            .frame(maxWidth: .infinity)
    }
}

public extension Pill where Content == Text {
    init(_ text: Text) {
        self.init { text }
    }
}

/// A small capsule: "You", a role, "This device", "+3", a video's length.
public struct Tag: View {
    public enum Style: Sendable {
        /// Tinted text on a faint fill of the same colour.
        case tinted(Color)
        /// White on dark glass, over a picture.
        case onMedia
    }

    let text: Text
    let style: Style

    public init(_ text: Text, style: Style = .tinted(.secondary)) {
        (self.text, self.style) = (text, style)
    }

    public var body: some View {
        switch style {
        case .tinted(let color):
            label.foregroundStyle(color).background(color.opacity(0.15), in: .capsule)

        case .onMedia:
            label.foregroundStyle(.white).background(.black.opacity(0.45), in: .capsule)
        }
    }

    private var label: some View {
        text.font(.caption2.weight(.semibold)).monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
    }
}
