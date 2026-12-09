import SwiftUI
import UIKit

/// Any emoji as a reaction (XEP-0444), from the "+" after the message menu's quick six (anotherim-js
/// emoji-picker.ts): under the sheet's bar a search over the emoji's names and keywords and the groups' tabs, the
/// clock first (the ones picked here last); under them the group in a grid. The ones we reacted with stand on the
/// accent's wash, and one picked again is taken back. The skin tone is the bar's trailing menu, remembered. On a
/// Mac the search has the keys at once and Return picks the first match.
struct ChatReactionPicker: View {
    @ObservedObject var preferences: EmojiPreferences
    let selectedReactions: Set<String>
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var catalog: EmojiCatalog?
    @State private var failed = false
    @State private var picked: String?
    @State private var query = ""
    @State private var focusRequests = 0

    var body: some View {
        panel
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .kitBar(
                leading: { KitCloseButton { dismiss() } },
                title: { KitBarTitle(title: String(localized: "Chat.reactions.add", defaultValue: "Add reaction")) },
                trailing: { toneMenu },
                strip: { searchAndTabs }
            )
            .task {
                // a pointer reader goes straight to typing; a phone's keyboard is not raised over the grid
                if SharedStyle.isMac { focusRequests += 1 }
                await preferences.load()
                if catalog == nil { await load() }
            }
    }
}

private extension ChatReactionPicker {
    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var shownTab: String? {
        catalog.map { EmojiRules.shownTab(picked: picked, groups: $0.groups.map(\.key), hasRecents: !preferences.recents.isEmpty) }
    }

    var shown: EmojiSection? {
        guard let catalog, let tab = shownTab else { return nil }
        return catalog.section(tab: tab, query: query, recents: preferences.recents, tone: preferences.tone)
    }

    var searchAndTabs: some View {
        VStack(spacing: 0) {
            KitSearchField(prompt: String(localized: "Chat.reactions.search", defaultValue: "Search emoji"), text: $query, focusRequests: focusRequests) {
                if isSearching, let first = shown?.emoji.first { pick(first) }
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
            if let catalog {
                KitPictureTabs(
                    tabs: tabs(catalog),
                    selection: isSearching ? nil : shownTab,
                    onSelect: { key in
                        query = ""
                        picked = key
                    },
                    picture: { key in
                        if key == EmojiRules.recentTab {
                            Image(systemName: "clock").font(SharedStyle.Fonts.glyph)
                        } else {
                            Text(EmojiGroupNames.glyph(key)).font(SharedStyle.Fonts.title2)
                        }
                    }
                )
            }
        }
    }

    func tabs(_ catalog: EmojiCatalog) -> [KitPictureTab<String>] {
        var list: [KitPictureTab<String>] = []
        if !preferences.recents.isEmpty { list.append(.init(id: EmojiRules.recentTab, label: EmojiGroupNames.recent)) }
        list += catalog.groups.map { .init(id: $0.key, label: EmojiGroupNames.name($0.key)) }
        return list
    }

    @ViewBuilder
    var panel: some View {
        if failed {
            KitEmptyState(title: String(localized: "Chat.reactions.loadFailed", defaultValue: "The emoji did not load"), systemImage: "face.dashed") {
                Button(String(localized: "Chat.reactions.retry", defaultValue: "Try again")) { Task { await load() } }
                    .buttonStyle(.kitSecondary)
            }
        } else if let shown {
            ScrollView {
                if shown.emoji.isEmpty {
                    KitEmptyState(title: String(localized: "Chat.reactions.noMatch", defaultValue: "No emoji matches that"), systemImage: "magnifyingglass")
                        .padding(.top, SharedStyle.Space.x32)
                } else {
                    grid(shown)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            // a tab or a search starts at the top
            .id(isSearching ? "search" : shownTab ?? "")
        } else {
            ProgressView()
        }
    }

    func grid(_ section: EmojiSection) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            KitSectionTitle(text: EmojiGroupNames.title(section.title))
                .padding(.horizontal, SharedStyle.Space.x8)
                .padding(.top, SharedStyle.Space.x12)
                .padding(.bottom, SharedStyle.Space.x6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: SharedStyle.Size.hitTarget), spacing: SharedStyle.Space.x2)], spacing: SharedStyle.Space.x2) {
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
        return Button { pick(emoji) } label: {
            Text(emoji)
                .font(SharedStyle.Fonts.largeTitle)
                .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                .background {
                    if mine {
                        RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                            .fill(SharedStyle.Colors.Elements.active.opacity(0.14))
                    }
                }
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
                .font(SharedStyle.Fonts.title3)
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "Chat.reactions.tone", defaultValue: "Skin tone"))
    }

    func toneSample(_ tone: Int) -> String {
        catalog?.toned(EmojiRules.toneSample, tone) ?? EmojiRules.toneSample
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
