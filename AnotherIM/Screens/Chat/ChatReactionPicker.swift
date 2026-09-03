import SwiftUI

struct ChatReactionPicker: View {
    @Environment(\.dismiss) private var dismiss

    let selectedReactions: Set<String>
    let onSelect: (String) -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: SharedStyle.Spacing.small),
        count: 7
    )

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Spacing.big) {
                    ForEach(ChatReactionCatalog.groups.indices, id: \.self) { groupIndex in
                        let group = ChatReactionCatalog.groups[groupIndex]
                        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                            Text(LocalizedStringKey(group.titleKey))
                                .font(SharedStyle.Fonts.body3semibold)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .padding(.horizontal, SharedStyle.Padding.default)

                            LazyVGrid(columns: columns, spacing: SharedStyle.Spacing.small) {
                                ForEach(group.emojis, id: \.self) { reaction in
                                    reactionButton(reaction)
                                }
                            }
                            .padding(.horizontal, SharedStyle.Padding.small)
                        }
                    }
                }
                .padding(.vertical, SharedStyle.Padding.default)
            }
        }
        .gradientBackground()
    }
}

private extension ChatReactionPicker {
    var header: some View {
        HStack {
            Text(String(localized: "Chat.reactions.title"))
                .font(SharedStyle.Fonts.title1)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel(.globalCancel)
        }
        .foregroundStyle(SharedStyle.Colors.Text.main)
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.small)
    }

    func reactionButton(_ reaction: String) -> some View {
        Button {
            onSelect(reaction)
            dismiss()
        } label: {
            Text(reaction)
                .font(.system(size: 28))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    selectedReactions.contains(reaction)
                        ? SharedStyle.Colors.Elements.active.opacity(0.14)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                )
        }
        .buttonStyle(.plain)
    }
}

struct ChatReactionGroup: Sendable {
    let titleKey: String
    let emojis: [String]
}

enum ChatReactionCatalog {
    static let quick = [
        "👍",
        "❤️",
        "😂",
        "🔥",
        "😮",
        "😢"
    ]

    static let groups = [
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.smileys",
            emojis: emojiList(
                "😀😃😄😁😆😅😂🤣☺️😊😇🙂🙃😉😌😍🥰😘😗😙😚😋😛😝😜🤪🤨🧐🤓😎🥸🤩🥳😏😒😞😔😟😕🙁☹️😣😖😫😩🥺😢😭😤😠😡🤬🤯😳🥵🥶😱😨😰😥😓🤗🤔🫡🤭🫢🫣🤫🤥😶🫥😐🫤😑😬🙄😯😦😧😮😲🥱😴🤤😪😵🤐🥴🤢🤮🤧😷🤒🤕"
            )
        ),
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.gestures",
            emojis: emojiList(
                "👋🤚🖐️✋🖖🫱🫲🫳🫴👌🤌🤏✌️🤞🫰🤟🤘🤙👈👉👆👇☝️🫵👍👎✊👊🤛🤜👏🙌🫶👐🤲🤝🙏✍️💅🤳💪🦾🦿🦵🦶👂👃🧠🫀🫁👀👁️👄🫦"
            )
        ),
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.hearts",
            emojis: emojiList(
                "❤️🩷🧡💛💚💙🩵💜🤎🖤🩶🤍💔❤️‍🔥❤️‍🩹❣️💕💞💓💗💖💘💝💟💋✨⭐🌟💫⚡🔥💥"
            )
        ),
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.nature",
            emojis: emojiList(
                "🐶🐱🐭🐹🐰🦊🐻🐼🐻‍❄️🐨🐯🦁🐮🐷🐸🐵🙈🙉🙊🐔🐧🐦🐤🦄🐝🪲🦋🐌🐞🐢🐍🦎🦖🐙🦑🦀🐠🐟🐬🐳🌸🌹🌺🌻🌼🌷🌱🌿☘️🍀🌵🌴🌲🍎🍐🍊🍋🍌🍉🍇🍓🫐🍒🍑🥭🍍🥝🍅🥑🥦🌶️🍕🍔🍟🌭🍿🍩🍪🎂🍰☕🍵"
            )
        ),
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.activities",
            emojis: emojiList(
                "⚽🏀🏈⚾🎾🏐🏉🥏🎱🏓🏸🥅⛳🛝🛹🎣🤿🎽🎿🛷🥌🎯🪀🪁🔫🎱🔮🎮🕹️🎰🎲🧩🧸🪅🪩🎨🎬🎤🎧🎼🎹🥁🎷🎺🎸🪕🎻📱💻⌨️🖥️🖨️⌚📷📸🎥📺📻💡🔦📚📖✏️🖊️📝📌📍📎🔗🔒🔓🔑🛠️⚙️🧲🧪🔬🔭"
            )
        ),
        ChatReactionGroup(
            titleKey: "Chat.reactions.category.symbols",
            emojis: emojiList(
                "✅❌⭕❗❓‼️⁉️💯🔴🟠🟡🟢🔵🟣⚫⚪🟤🔶🔷🔸🔹🔺🔻💠🔘🔳🔲▪️▫️◾◽◼️◻️⬛⬜🟥🟧🟨🟩🟦🟪🟫♻️⚠️🚫⛔🔞📵🔕🔔💬💭🗯️"
            )
        )
    ]

    private static func emojiList(_ value: String) -> [String] {
        value.map(String.init)
    }
}
