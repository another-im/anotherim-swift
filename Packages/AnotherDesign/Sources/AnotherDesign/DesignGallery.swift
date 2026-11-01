import SwiftUI

/// Every token on one screen, to check them by eye on each OS and theme
/// (`remote.sh run -DesignGallery YES`, the Mac window until the shell comes).
public struct DesignGallery: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.regular) {
                Text(verbatim: "Today")
                    .font(.systemPill)
                    .foregroundStyle(.systemMessageText)
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, Space.tight)
                    .anotherGlass()
                    .frame(maxWidth: .infinity)

                bubble("Hi! Did the build pass on iOS 18?", outgoing: false)
                bubble("It did, and on 26 and 27 too. The Mac is next.", outgoing: true)

                HStack(spacing: Space.small) {
                    ForEach(AvatarTone.allCases, id: \.self) { tone in
                        Text(verbatim: String(tone.rawValue.prefix(1)).uppercased())
                            .font(.headline)
                            .foregroundStyle(tone.ink)
                            .frame(width: AvatarSize.small, height: AvatarSize.small)
                            .background(tone.fill, in: .circle)
                    }
                }

                HStack(spacing: Space.medium) {
                    ForEach([("positive", Color.positive), ("warning", .warning), ("negative", .negative), ("caution", .caution)], id: \.0) { name, color in
                        Label { Text(verbatim: name) } icon: { Circle().fill(color).frame(width: 10, height: 10) }
                            .font(.listMeta)
                    }
                }

                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(verbatim: "Alice").font(.listTitle)
                    Text(verbatim: "See you tomorrow at the station").font(.listPreview).foregroundStyle(.secondary)
                    Text(verbatim: "12:41").font(.listMeta).foregroundStyle(.secondary)
                }

                Button {} label: {
                    Text(verbatim: "Send").font(.body.weight(.semibold)).foregroundStyle(.onAccent)
                        .padding(.horizontal, Space.large).padding(.vertical, Space.small)
                        .background(.accent, in: .capsule)
                }
                .buttonStyle(.plain)
            }
            .padding(Space.regular)
        }
        .background(Color.wallpaperBase.ignoresSafeArea())
    }

    private func bubble(_ text: String, outgoing: Bool) -> some View {
        Text(verbatim: text)
            .font(.messageBody)
            .foregroundStyle(outgoing ? Color.bubbleOutgoingText : .bubbleIncomingText)
            .padding(Bubble.padding)
            .background(
                outgoing ? AnyShapeStyle(.bubbleOutgoing) : AnyShapeStyle(.bubbleIncoming),
                in: .rect(cornerRadius: Bubble.radius)
            )
            .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
    }
}

#Preview {
    DesignGallery()
}
