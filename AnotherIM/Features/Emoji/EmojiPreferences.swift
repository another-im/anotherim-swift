import Combine
import Foundation

/// What the reaction picker remembers, in the profile's settings as
/// anotherim-js keeps them (state/emoji-recents.ts), under the same keys:
/// the emoji picked there last (`emoji_recents`, a JSON list, newest first)
/// and the skin tone (`emoji_tone`, 0 for none to 5). Only a pick in the
/// picker is remembered, not one of the menu's quick six. Read the first
/// time the picker opens; one for the app's life (`for(environment:)`).
@MainActor
final class EmojiPreferences: ObservableObject {
    /// The emoji picked last, newest first.
    @Published private(set) var recents: [String] = []
    /// 0 (none) to 5, light to dark.
    @Published private(set) var tone = 0

    private let api: @MainActor () -> TackyAPI?
    private var read = false

    init(api: @escaping @MainActor () -> TackyAPI?) {
        self.api = api
    }

    private static var shared: EmojiPreferences?

    /// The app's one, made on first use.
    static func `for`(environment: AppEnvironment) -> EmojiPreferences {
        if let shared { return shared }
        let made = EmojiPreferences { [weak environment] in try? environment?.api() }
        shared = made
        return made
    }

    /// Read both settings once; while there is no runtime it does nothing,
    /// and the next call tries again.
    func load() async {
        guard !read, let api = api() else { return }
        read = true
        let recentsText = (try? await api.settingGet(EmojiRules.recentsKey)) ?? ""
        let toneText = (try? await api.settingGet(EmojiRules.toneKey)) ?? ""
        // A pick made meanwhile is kept before what the setting said.
        recents = recents.reversed().reduce(EmojiRules.recents(fromSetting: recentsText)) { list, emoji in
            EmojiRules.remembering(emoji, in: list)
        }
        tone = EmojiRules.tone(fromSetting: toneText)
    }

    /// `emoji` picked now: first in the clock tab.
    func remember(_ emoji: String) {
        recents = EmojiRules.remembering(emoji, in: recents)
        let text = EmojiRules.settingText(recents: recents)
        guard let api = api() else { return }
        Task { await api.settingSet(EmojiRules.recentsKey, value: text) }
    }

    func setTone(_ value: Int) {
        tone = EmojiRules.tone(fromSetting: String(value))
        guard let api = api() else { return }
        let text = String(tone)
        Task { await api.settingSet(EmojiRules.toneKey, value: text) }
    }
}

/// The picker's remembering, apart from the settings it is kept in.
enum EmojiRules {
    static let recentsKey = "emoji_recents"
    static let toneKey = "emoji_tone"
    /// How many the clock tab keeps.
    static let recentsMax = 32
    /// The clock tab's key among the groups'.
    static let recentTab = "recent"
    /// The tone choices' sample, none then light to dark.
    static let toneSample = "\u{270B}"

    /// The tab shown: the one picked while it is there, else the clock when
    /// it has any, else the first group.
    static func shownTab(picked: String?, groups: [String], hasRecents: Bool) -> String {
        if picked == recentTab, hasRecents { return recentTab }
        if let picked, groups.contains(picked) { return picked }
        return hasRecents ? recentTab : (groups.first ?? "")
    }

    /// The setting's list: strings only, empty ones dropped; anything else
    /// (never written, another client's garbage) is none.
    static func recents(fromSetting text: String) -> [String] {
        guard let data = text.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        return list.compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    static func settingText(recents: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: recents),
              let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        return text
    }

    /// `emoji` picked now: first, once, the list cut to `recentsMax`.
    static func remembering(_ emoji: String, in list: [String]) -> [String] {
        Array(([emoji] + list.filter { $0 != emoji }).prefix(recentsMax))
    }

    /// 0 to 5; anything else is 0, no tone.
    static func tone(fromSetting text: String) -> Int {
        guard let value = Int(text), (0 ... 5).contains(value) else { return 0 }
        return value
    }
}
