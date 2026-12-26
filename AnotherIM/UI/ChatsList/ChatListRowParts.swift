import SwiftUI

/// A list row's picture with one mark on its lower right corner: a group's, or a person's presence. The network
/// is not on it but before the name (`ChatListName`).
struct ChatListAvatar: View {
    /// not observed: the picture observes its own pair
    let avatars: AvatarService
    let peer: BareJID?
    let account: BareJID
    /// what the letter is taken from; nil for the address
    var name: String?
    /// the glyph's colour where the chat has no address to draw a picture by
    var seed = ""
    var isRoom = false
    /// an xmpp show for the dot; nil draws none
    var presence: String?
    /// the row's ground, cutting the mark out of the picture
    var ring: Color = SharedStyle.Colors.Background.light

    var body: some View {
        picture
            .overlay(alignment: .bottomTrailing) {
                if isRoom {
                    KitGroupBadge(ring: ring)
                        .offset(x: SharedStyle.Space.x4, y: SharedStyle.Space.x4)
                }
            }
    }

    @ViewBuilder private var picture: some View {
        if let peer {
            KitAvatar(avatars: avatars, jid: peer, account: account, size: .chatList, name: name, showsNetwork: false, presence: isRoom ? nil : presence, ring: ring)
        } else {
            KitGlyphAvatar(systemImage: "bubble.left", seed: seed, size: .chatList)
        }
    }
}

/// A list row's name with its marks before it, the network's and a secret chat's lock. The marks stand over blank
/// room at the first line's start, so a name wrapped at a large text size goes on from the column's edge.
struct ChatListName: View {
    /// not observed: asked for the network alone
    let avatars: AvatarService
    let name: String
    let peer: BareJID?
    let account: BareJID
    var isRoom = false
    var isSecret = false
    var isItalic = false
    /// an address in the name's place, drawn as the line under a name
    var isAddress = false
    var color: Color = SharedStyle.Colors.Text.main
    /// the marks' one colour on a filled row; nil for each mark's own
    var markColor: Color?
    @State private var asked: ChatNetwork?

    private struct Mark: Identifiable {
        let id: String
        let symbol: String
        let font: Font
        let color: Color
        let label: String
    }

    private var network: ChatNetwork? {
        asked ?? peer.flatMap { GatewayDomains.shared.knownNetwork(of: $0.rawValue, acc: account.rawValue) }
    }

    private var marks: [Mark] {
        var marks: [Mark] = []
        if let network {
            marks.append(Mark(id: "network", symbol: network.symbol, font: SharedStyle.Fonts.footnote, color: network.ink, label: network.label(isRoom: isRoom)))
        }
        if isSecret {
            marks.append(Mark(id: "secret", symbol: "lock.fill", font: SharedStyle.Fonts.caption2, color: SharedStyle.Colors.Status.green, label: SecretWords.title))
        }
        return marks
    }

    var body: some View {
        let marks = marks
        ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
            (marks.isEmpty ? Text(name) : Text(ChatListMarkSlot.indent(marks.count)) + Text(name))
                .font(isAddress ? SharedStyle.Fonts.rowPreview : SharedStyle.Fonts.rowTitle)
                .foregroundStyle(color)
                .italic(isItalic)
                .lineLimit(isAddress ? 1 : SharedStyle.ChatList.nameLines)
                .truncationMode(isAddress ? .middle : .tail)
                .accessibilityLabel((marks.map(\.label) + [name]).joined(separator: ", "))
            HStack(alignment: .firstTextBaseline, spacing: ChatListMarkSlot.gap) {
                ForEach(marks) { mark in
                    Image(systemName: mark.symbol)
                        .font(mark.font)
                        .foregroundStyle(markColor ?? mark.color)
                        .frame(width: ChatListMarkSlot.width)
                }
            }
            .accessibilityHidden(true)
        }
        .task(id: peer.map { "\(account.rawValue)|\($0.rawValue)" }) {
            guard let peer else { return }
            asked = await avatars.network(of: peer, account: account)
        }
    }
}

/// The room a mark takes before a line's words, the same on the name's line and the preview's.
@MainActor
enum ChatListMarkSlot {
    static let gap = SharedStyle.Space.x6

    /// not a scaled metric: the row reads nothing from the environment it draws by, so `==` alone decides
    /// whether it is drawn again
    static var width: CGFloat {
        SharedStyle.scaled(SharedStyle.Size.markSlot, relativeTo: .caption1)
    }

    /// blank room for the marks and the gap after each, drawn over by them
    static func indent(_ marks: Int = 1) -> Image {
        Image(size: CGSize(width: CGFloat(marks) * (width + gap), height: 1)) { _ in }
    }
}

/// A list row's words pinned to its top. At the accessibility sizes the time and the marks go to a line of their own
/// under the words, so a name has the column's width and may take two lines; the room for the longest is kept
/// under a shorter one, so a network's mark come late never makes the row higher.
struct ChatListColumn<Content: View, Foot: View>: View {
    @ViewBuilder let content: Content
    /// the time and the marks, drawn at the accessibility sizes alone
    @ViewBuilder let foot: Foot

    var body: some View {
        ZStack(alignment: .topLeading) {
            if SharedStyle.ChatList.isLargeText {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(verbatim: " ")
                        .font(SharedStyle.Fonts.rowTitle)
                        .lineLimit(SharedStyle.ChatList.nameLines, reservesSpace: true)
                    Text(verbatim: " ")
                        .font(SharedStyle.Fonts.rowPreview)
                        .lineLimit(SharedStyle.ChatList.previewLines, reservesSpace: true)
                    footLine
                }
                .hidden()
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                content
                if SharedStyle.ChatList.isLargeText { footLine }
            }
        }
        // the name keeps its place whatever is under it: the text starts at the row's top
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var footLine: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            foot
            Spacer(minLength: 0)
        }
    }
}

@MainActor
extension SharedStyle.ChatList {
    static var isLargeText: Bool {
        TextScale.shared.dynamicTypeSize.isAccessibilitySize
    }

    static var nameLines: Int { isLargeText ? 2 : 1 }
}
