import SwiftUI
import UIKit

/// Any emoji as a reaction (XEP-0444), opened by the triangle of the message menu's quick six in the menu itself, the
/// actions making way, as Telegram's reactions expand (ReactionContextNode): a search over the emoji's CLDR names
/// and keywords (anotherim-js views/emoji-picker.ts), the skin tone, remembered (`EmojiPreferences`), a strip of the
/// parts, the clock first (the ones picked here last), then Unicode's groups, and under it every part in one grid of
/// as many columns as the quick line has places. The ones we already reacted with are marked, and picking one again
/// takes it back, as the quick ones do. Only the lines in sight are drawn. On a Mac the search field takes the keys
/// at once, and Return picks the first match.
struct ChatReactionPicker: View {
    @ObservedObject var preferences: EmojiPreferences
    let mine: Set<String>
    let onPick: (String) -> Void

    @State private var catalog: EmojiCatalog?
    @State private var failed = false
    @State private var query = ""
    @State private var rows: [EmojiGridRow] = []
    /// the part at the grid's top, lit in the strip
    @State private var current: String?
    @State private var position = ScrollPosition(idType: String.self)
    @State private var focusRequests = 0

    /// a column under each of the quick line's places, the triangle too
    static let columns = ChatReactionCatalog.quick.count + 1

    var body: some View {
        VStack(spacing: SharedStyle.Space.x6) {
            HStack(spacing: SharedStyle.Space.x6) {
                KitSearchField(
                    prompt: String(localized: "Chat.reactions.search", defaultValue: "Search emoji"),
                    text: $query,
                    focusRequests: focusRequests,
                    onSubmit: pickFirstMatch
                )
                toneMenu
            }
            .padding(.horizontal, SharedStyle.Space.x8)
            if catalog != nil, !isSearching {
                strip
            }
            panel
                .frame(height: SharedStyle.Size.reactionGrid)
        }
        .padding(.top, SharedStyle.Space.x4)
        .task {
            // a pointer reader goes straight to typing; a phone's keyboard is not raised over the grid it came to tap
            if SharedStyle.isMac { focusRequests += 1 }
            await preferences.load()
            if catalog == nil { await load() }
        }
        .onChange(of: query) { refresh() }
        .onChange(of: preferences.tone) { refresh() }
        .onChange(of: preferences.recents) { refresh() }
    }

    /// `emoji` picked: kept first in the clock, then sent as the quick ones are
    func pick(_ emoji: String) {
        preferences.remember(emoji)
        onPick(emoji)
    }
}

// MARK: - Parts

private extension ChatReactionPicker {
    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// the parts' keys, the clock first when it has any
    var keys: [String] {
        (preferences.recents.isEmpty ? [] : [EmojiRules.recentTab]) + (catalog?.groups.map(\.key) ?? [])
    }

    /// the kit's picture tabs of emoji groups: a tap scrolls the grid to the part, the part at the grid's
    /// top is the one lit
    var strip: some View {
        KitPictureTabs(
            tabs: keys.map { KitPictureTab(id: $0, label: $0 == EmojiRules.recentTab ? EmojiGroupNames.recent : EmojiGroupNames.name($0)) },
            selection: current ?? keys.first,
            onSelect: { key in
                position.scrollTo(id: key + "|0", anchor: .top)
                current = key
            },
            picture: { key in
                if key == EmojiRules.recentTab {
                    Image(systemName: "clock")
                        .font(SharedStyle.Fonts.glyph)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    Text(EmojiGroupNames.glyph(key))
                        .font(SharedStyle.Fonts.title3)
                }
            }
        )
    }

    @ViewBuilder
    var panel: some View {
        if failed {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                note(String(localized: "Chat.reactions.loadFailed", defaultValue: "The emoji did not load"))
                Button(String(localized: "Chat.reactions.retry", defaultValue: "Try again")) {
                    Task { await load() }
                }
                .padding(.horizontal, SharedStyle.Space.x16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if catalog == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            note(String(localized: "Chat.reactions.noMatch", defaultValue: "No emoji matches that"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.isHeading {
                            heading(row.section)
                        } else {
                            line(row.emoji)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, SharedStyle.Space.x8)
                .padding(.bottom, SharedStyle.Space.x8)
            }
            .scrollPosition($position, anchor: .top)
            .onScrollTargetVisibilityChange(idType: String.self) { ids in
                guard let top = ids.first else { return }
                let key = EmojiGridRow.sectionKey(of: top)
                if key != current { current = key }
            }
        }
    }

    func heading(_ title: EmojiSection.Title) -> some View {
        Text(EmojiGroupNames.title(title))
            .font(SharedStyle.Fonts.sectionTitle)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.top, SharedStyle.Space.x8)
            .padding(.bottom, SharedStyle.Space.x4)
            .accessibilityAddTraits(.isHeader)
    }

    /// a line's emoji, each under its column; a short last line keeps them so
    func line(_ emoji: [String]) -> some View {
        HStack(spacing: 0) {
            ForEach(emoji, id: \.self) { emoji in
                ChatReactionCell(emoji: emoji, name: catalog?.name(of: emoji) ?? "", isMine: mine.contains(emoji)) {
                    pick(emoji)
                }
            }
            ForEach(emoji.count ..< Self.columns, id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
        }
        // as the quick line's
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    var toneMenu: some View {
        Menu {
            Picker(
                String(localized: "Chat.reactions.tone", defaultValue: "Skin tone"),
                selection: Binding(get: { preferences.tone }, set: { preferences.setTone($0) })
            ) {
                ForEach(0 ..< 6, id: \.self) { tone in
                    Text("\(toneSample(tone))  \(EmojiGroupNames.toneName(tone))").tag(tone)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text(toneSample(preferences.tone))
                .font(SharedStyle.Fonts.title3)
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Chat.reactions.tone", defaultValue: "Skin tone"))
    }

    func toneSample(_ tone: Int) -> String {
        catalog?.toned(EmojiRules.toneSample, tone) ?? EmojiRules.toneSample
    }

    func note(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .padding(SharedStyle.Space.x16)
    }

    func pickFirstMatch() {
        guard isSearching, let first = rows.first(where: { !$0.isHeading })?.emoji.first else { return }
        pick(first)
    }

    /// the grid's lines, worked out once per search, tone or clock, not per drawing
    func refresh() {
        guard let catalog else { return rows = [] }
        rows = EmojiRules.rows(
            catalog.sections(query: query, recents: preferences.recents, tone: preferences.tone),
            columns: Self.columns
        )
    }

    func load() async {
        failed = false
        let loaded = await Task.detached(priority: .userInitiated) { EmojiCatalog.bundled }.value
        catalog = loaded
        failed = loaded == nil
        refresh()
    }
}

/// One emoji of the grid: a ring under ours, lit under the pointer, its name on hover.
private struct ChatReactionCell: View {
    let emoji: String
    let name: String
    let isMine: Bool
    let action: () -> Void

    @State private var isHovered = false
    @ScaledMetric(relativeTo: .title2) private var height = SharedStyle.Size.reactionCell

    var body: some View {
        Button(action: action) {
            Text(emoji)
                .font(SharedStyle.Fonts.title2)
                .frame(maxWidth: .infinity, minHeight: max(height, SharedStyle.Size.reactionCell))
                .background {
                    if isMine {
                        Circle().fill(SharedStyle.Colors.Elements.active.opacity(0.18))
                    } else if isHovered {
                        Circle().fill(Color(.systemFill))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(name.isEmpty ? emoji : name)
        .accessibilityLabel(name.isEmpty ? emoji : name)
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }
}

enum ChatReactionCatalog {
    /// The quick six on the message menu (C5), as the Qt and JS clients have them.
    static let quick = [
        "👍",
        "❤️",
        "😂",
        "😮",
        "😢",
        "🙏"
    ]
}

/// The picker's words for its groups and tones, and each group tab's picture.
enum EmojiGroupNames {
    static var recent: String {
        String(localized: "Chat.reactions.recent", defaultValue: "Recently used")
    }

    static func title(_ title: EmojiSection.Title) -> String {
        switch title {
        case .search: String(localized: "Chat.reactions.results", defaultValue: "Search results")
        case .recent: recent
        case .group(let key): name(key)
        }
    }

    static func glyph(_ key: String) -> String {
        switch key {
        case "smileys": "\u{1F600}"
        case "people": "\u{1F44B}"
        case "nature": "\u{1F43B}"
        case "food": "\u{1F354}"
        case "travel": "\u{2708}\u{FE0F}"
        case "activities": "\u{26BD}"
        case "objects": "\u{1F4A1}"
        case "symbols": "\u{2764}\u{FE0F}"
        case "flags": "\u{1F3F3}\u{FE0F}"
        default: "\u{2753}"
        }
    }

    static func name(_ key: String) -> String {
        switch key {
        case "smileys": String(localized: "Chat.reactions.group.smileys", defaultValue: "Smileys & emotion")
        case "people": String(localized: "Chat.reactions.group.people", defaultValue: "People & body")
        case "nature": String(localized: "Chat.reactions.group.nature", defaultValue: "Animals & nature")
        case "food": String(localized: "Chat.reactions.group.food", defaultValue: "Food & drink")
        case "travel": String(localized: "Chat.reactions.group.travel", defaultValue: "Travel & places")
        case "activities": String(localized: "Chat.reactions.group.activities", defaultValue: "Activities")
        case "objects": String(localized: "Chat.reactions.group.objects", defaultValue: "Objects")
        case "symbols": String(localized: "Chat.reactions.group.symbols", defaultValue: "Symbols")
        case "flags": String(localized: "Chat.reactions.group.flags", defaultValue: "Flags")
        default: key
        }
    }

    static func toneName(_ tone: Int) -> String {
        switch tone {
        case 1: String(localized: "Chat.reactions.tone.light", defaultValue: "Light skin tone")
        case 2: String(localized: "Chat.reactions.tone.mediumLight", defaultValue: "Medium-light skin tone")
        case 3: String(localized: "Chat.reactions.tone.medium", defaultValue: "Medium skin tone")
        case 4: String(localized: "Chat.reactions.tone.mediumDark", defaultValue: "Medium-dark skin tone")
        case 5: String(localized: "Chat.reactions.tone.dark", defaultValue: "Dark skin tone")
        default: String(localized: "Chat.reactions.tone.none", defaultValue: "No skin tone")
        }
    }
}
