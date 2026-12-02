import SwiftUI

/// What of a room's channel reaches us while we are away (anotherim-js views/mux-notify.ts, mux-0 §8.2):
/// all messages, mentions or nothing, whether that is our own choice or the room's default (and for
/// which hat), and Reset to default where the room has default rules. The service's delivery, not the
/// app's mute.
struct Muc2ChannelNotifySheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let owner: BareJID
    let room: String
    let channel: String
    /// The room keeps default rules (its disco#info's `…#default-subscriptions`).
    let roomHasDefaults: Bool

    @State private var row: TackyTypes.MuxSubscription?
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?

    static let levels = ["all", "mentions", "none"]
    static let hatPrefix = "https://ns.another.im/mux/hat/"
    static let defaultsFeature = "https://ns.another.im/mux/0#default-subscriptions"

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    Picker(String(localized: "Muc2.notify.about", defaultValue: "Notify me about"), selection: Binding(
                        get: { Self.shown(row?.level) },
                        set: { level in set(level) }
                    )) {
                        ForEach(Self.levels, id: \.self) { level in
                            Text(Self.title(level)).tag(level)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .disabled(busy || !loaded)
                } header: {
                    Text(source)
                }
                if loaded, row?.origin == "explicit", roomHasDefaults {
                    SharedSection {
                        Button(String(localized: "Muc2.notify.reset", defaultValue: "Reset to default")) { set("default") }
                            .disabled(busy)
                    }
                }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(String(localized: "Muc2.notify.title", defaultValue: "Channel notifications"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(.globalOk) { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private var source: String {
        guard loaded else { return String(localized: "Muc2.notify.loading", defaultValue: "Loading…") }
        guard let row, row.origin == "explicit" else {
            if let hat = row?.hat, !hat.isEmpty {
                return String(localized: "Muc2.notify.defaultFor", defaultValue: "Default for \(Self.hatTitle(hat))")
            }
            return String(localized: "Muc2.notify.default", defaultValue: "Default")
        }
        return String(localized: "Muc2.notify.yours", defaultValue: "Your choice")
    }

    // MARK: Words

    /// `presence` delivers everything, as `all` does.
    static func shown(_ level: String?) -> String {
        switch level {
        case "all", "presence": "all"
        case "mentions": "mentions"
        default: "none"
        }
    }

    static func title(_ level: String) -> String {
        switch level {
        case "all": String(localized: "Muc2.notify.all", defaultValue: "All messages")
        case "mentions": String(localized: "Muc2.notify.mentions", defaultValue: "Mentions")
        default: String(localized: "Muc2.notify.none", defaultValue: "Nothing")
        }
    }

    /// The built-in hats in words; a room's own by the end of its URI.
    static func hatTitle(_ uri: String) -> String {
        switch uri {
        case hatPrefix + "everyone": String(localized: "Muc2.hat.everyone", defaultValue: "Everyone")
        case hatPrefix + "member": String(localized: "Muc2.hat.member", defaultValue: "Members")
        case hatPrefix + "moderator": String(localized: "Muc2.hat.moderator", defaultValue: "Moderators")
        case hatPrefix + "admin": String(localized: "Muc2.hat.admin", defaultValue: "Admins")
        case hatPrefix + "owner": String(localized: "Muc2.hat.owner", defaultValue: "Owners")
        default: uri.split(whereSeparator: { "/#:".contains($0) }).last.map(String.init) ?? uri
        }
    }

    // MARK: Acting

    private func take(_ rows: [TackyTypes.MuxSubscription]) {
        row = rows.first { $0.channel.lowercased() == channel.lowercased() }
        loaded = true
    }

    private func load() async {
        guard let api else { return }
        do {
            take(try await api.muc2Subscriptions(owner.rawValue, room: room))
        } catch {
            loaded = true
            self.error = XMPPError.from(error).message
        }
    }

    private func set(_ level: String) {
        guard let api else { return }
        busy = true
        error = nil
        Task {
            do {
                take(try await api.muc2SetSubscription(owner.rawValue, room: room, channel: channel, level: level))
            } catch {
                self.error = XMPPError.from(error).message
            }
            busy = false
        }
    }
}
