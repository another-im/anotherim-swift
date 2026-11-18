import SwiftUI
import UIKit

/// Any emoji as a reaction (XEP-0444), opened by the "+" after the message
/// menu's quick six (anotherim-js views/emoji-picker.ts in the
/// `reaction-picker` sheet). A search over the emoji's CLDR names and
/// keywords; a skin tone, remembered (`EmojiPreferences`); a row of tabs,
/// the clock first (the ones picked here last), then Unicode's groups; under
/// them the group's emoji in a grid. The ones we already reacted with are
/// marked, and picking one again takes it back, as the quick ones do. On a
/// Mac the search field takes the keys at once, and Return picks the first
/// match.
struct ChatReactionPicker: View {
    @ObservedObject var preferences: EmojiPreferences
    let selectedReactions: Set<String>
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var catalog: EmojiCatalog?
    @State private var failed = false
    @State private var picked: String?
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if catalog != nil {
                    tabs
                    Divider()
                }
                panel
            }
            .navigationTitle(String(localized: "Chat.reactions.add", defaultValue: "Add reaction"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Chat.reactions.search", defaultValue: "Search emoji"))
            )
            .searchFocused($searchFocused)
            .onSubmit(of: .search) {
                if isSearching, let first = shown?.emoji.first { pick(first) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    toneMenu
                }
            }
        }
        .task {
            // A pointer reader goes straight to typing; a phone's keyboard
            // is not raised over the grid it came to tap.
            if UIDevice.current.userInterfaceIdiom == .mac { searchFocused = true }
            await preferences.load()
            if catalog == nil { await load() }
        }
    }
}

// MARK: - Parts
private extension ChatReactionPicker {
    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var shownTab: String? {
        catalog.map { EmojiRules.shownTab(picked: picked, groups: $0.groups.map(\.key), hasRecents: !preferences.recents.isEmpty) }
    }

    /// What the grid holds now, its title still a key.
    var shown: EmojiSection? {
        guard let catalog, let tab = shownTab else { return nil }
        return catalog.section(tab: tab, query: query, recents: preferences.recents, tone: preferences.tone)
    }

    var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SharedStyle.Space.x2) {
                if !preferences.recents.isEmpty {
                    tabButton(EmojiRules.recentTab, label: EmojiGroupNames.recent) {
                        Image(systemName: "clock")
                            .font(SharedStyle.Fonts.glyph)
                    }
                }
                ForEach(catalog?.groups.map(\.key) ?? [], id: \.self) { key in
                    tabButton(key, label: EmojiGroupNames.name(key)) {
                        Text(EmojiGroupNames.glyph(key))
                            .font(.system(size: 20))
                    }
                }
            }
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.vertical, SharedStyle.Space.x4)
        }
    }

    func tabButton(_ key: String, label: String, @ViewBuilder content: () -> some View) -> some View {
        let selected = !isSearching && key == shownTab
        return Button {
            query = ""
            picked = key
        } label: {
            content()
                // The pictures muted while not picked, as the web's are.
                .grayscale(selected ? 0 : 1)
                .opacity(selected ? 1 : 0.7)
                .frame(width: 28, height: 28)
                .padding(SharedStyle.Space.x6)
                .foregroundStyle(selected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                .background(
                    selected ? SharedStyle.Colors.Elements.active.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    var panel: some View {
        if failed {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                note(String(localized: "Chat.reactions.loadFailed", defaultValue: "The emoji did not load."))
                Button(String(localized: "Chat.reactions.retry", defaultValue: "Try again")) {
                    Task { await load() }
                }
                .padding(.horizontal, SharedStyle.Space.x16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let shown {
            ScrollView {
                if shown.emoji.isEmpty {
                    note(String(localized: "Chat.reactions.noMatch", defaultValue: "No emoji matches that."))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    grid(shown)
                }
            }
            // A tab or a search starts at the top.
            .id(isSearching ? "search" : shownTab ?? "")
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func grid(_ section: EmojiSection) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text(EmojiGroupNames.title(section.title))
                .font(SharedStyle.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .padding(.horizontal, SharedStyle.Space.x4)
                .padding(.top, SharedStyle.Space.x12)
                .padding(.bottom, SharedStyle.Space.x6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: SharedStyle.Space.x2)], spacing: SharedStyle.Space.x2) {
                ForEach(section.emoji, id: \.self) { emoji in
                    cell(emoji)
                }
            }
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.bottom, SharedStyle.Space.x8)
    }

    func cell(_ emoji: String) -> some View {
        let mine = selectedReactions.contains(emoji)
        let name = catalog?.name(of: emoji) ?? ""
        return Button {
            pick(emoji)
        } label: {
            Text(emoji)
                .font(.system(size: 28))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    mine ? SharedStyle.Colors.Elements.active.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(name.isEmpty ? emoji : name)
        .accessibilityLabel(name.isEmpty ? emoji : name)
        .accessibilityAddTraits(mine ? .isSelected : [])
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
                .font(.system(size: 20))
        }
        .accessibilityLabel(String(localized: "Chat.reactions.tone", defaultValue: "Skin tone"))
    }

    func toneSample(_ tone: Int) -> String {
        catalog?.toned(EmojiRules.toneSample, tone) ?? EmojiRules.toneSample
    }

    func note(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .padding(.vertical, SharedStyle.Space.x16)
            .padding(.horizontal, SharedStyle.Space.x16)
    }

    func pick(_ emoji: String) {
        preferences.remember(emoji)
        onSelect(emoji)
        dismiss()
    }

    func load() async {
        failed = false
        let loaded = await Task.detached(priority: .userInitiated) { EmojiCatalog.bundled }.value
        catalog = loaded
        failed = loaded == nil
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
