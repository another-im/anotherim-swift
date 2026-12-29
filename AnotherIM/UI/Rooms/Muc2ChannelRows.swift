import SwiftUI

/// A channel on its room's page: its mark, its name, an unread count, and a button for what can be set on it.
struct Muc2ChannelRow: View {
    let title: String
    let systemImage: String
    var tint: Color = SharedStyle.Colors.Text.sub
    var value: String?
    var unread: UInt64 = 0
    var isMuted = false
    var isDimmed = false
    var isClear = false
    var hint: String?
    var menu: [KitMenuEntry] = []
    var action: (() -> Void)?

    static func title(_ channel: TackyTypes.MuxChannel) -> String {
        let name = channel.name ?? ""
        return name.isEmpty ? JIDText.localpart(RoomAddress.room(channel.jid)) : name
    }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Button(action: action ?? {}) {
                KitRow(
                    title: title, titleColor: isDimmed ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main,
                    leading: { Muc2ChannelMark(systemImage: systemImage, tint: tint) },
                    trailing: {
                        if let value {
                            Text(value)
                                .font(SharedStyle.Fonts.body)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                        if isClear {
                            Image(systemName: "lock.open")
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .accessibilityLabel(OMEMOChatWords.bridged)
                        }
                        if unread > 0 { KitCountBadge(count: unread, isMuted: isMuted) }
                    }
                )
            }
            .buttonStyle(.plain)
            .disabled(action == nil)
            .accessibilityHint(hint ?? "")
            if !menu.isEmpty {
                KitMenuButton(entries: { menu }, label: {
                    Image(systemName: "ellipsis")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                        .contentShape(Rectangle())
                })
                .accessibilityLabel(String(localized: "Muc2.channel.more", defaultValue: "More for \(title)"))
            }
        }
    }
}

/// A channel's mark in the slot a settings tile takes, so names stand one under the other.
struct Muc2ChannelMark: View {
    let systemImage: String
    var tint: Color = SharedStyle.Colors.Text.sub

    var body: some View {
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(tint)
            .frame(width: SharedStyle.Fonts.element(SharedStyle.Size.tile))
            .accessibilityHidden(true)
    }
}

/// A voice channel on its room's page: its row joins the call or brings its screen back, its chat when it has
/// one, and under them who is in the call now.
struct Muc2VoiceChannelRows: View {
    @ObservedObject var voice: Muc2VoiceStore
    let owner: BareJID
    let jid: String
    let title: String
    let mayModerate: Bool
    let onOpen: () -> Void
    let onOpenChat: () -> Void

    var body: some View {
        let info = voice.info(owner, jid)
        let isIn = voice.isInCall(owner, jid)
        let people = voice.occupants(owner, jid) ?? []
        Muc2ChannelRow(
            title: title,
            systemImage: isIn ? "speaker.wave.2.fill" : "speaker.wave.2",
            tint: isIn ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub,
            value: people.isEmpty ? nil : String(people.count),
            isDimmed: info?.transport == "none",
            hint: isIn
                ? String(localized: "Muc2.voice.open", defaultValue: "Opens the call")
                : String(localized: "Muc2.voice.join", defaultValue: "Joins the voice channel"),
            action: info?.transport == "none" ? nil : onOpen
        )
        // the channel's own chat (libtacky 1.3.0-rc9, mux-voice-0 §12) where its info says `chat`
        if info?.chat == true {
            Muc2ChannelRow(
                title: String(localized: "Muc2.voice.chat", defaultValue: "Chat"), systemImage: "bubble.left",
                hint: String(localized: "Muc2.voice.chat.hint", defaultValue: "Opens the voice channel's chat"), action: onOpenChat
            )
            .padding(.leading, SharedStyle.Space.x24)
        }
        ForEach(people) { occupant in
            Muc2VoiceOccupantRow(
                occupant: occupant,
                menu: mayModerate && !occupant.isSelf ? Muc2VoiceModeration.entries(voice: voice, owner: owner, jid: jid, occupant: occupant, stage: info?.stage ?? false) : []
            )
            .padding(.leading, SharedStyle.Space.x24)
        }
    }
}

/// One participant: the nick, the marks, and a moderator's button.
struct Muc2VoiceOccupantRow: View {
    let occupant: Muc2VoiceOccupant
    var menu: [KitMenuEntry] = []

    private var name: String { occupant.nick.isEmpty ? occupant.occupantID : occupant.nick }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Text(name)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
            Muc2VoiceMarks(occupant: occupant)
            if !menu.isEmpty {
                KitMenuButton(entries: { menu }, label: {
                    Image(systemName: "ellipsis")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                        .contentShape(Rectangle())
                })
                .accessibilityLabel(String(localized: "Muc2.voice.mod.menu", defaultValue: "Moderate \(name)"))
            }
        }
    }
}

/// Hand, live, camera, deafened or muted: a glyph each, red where a moderator did it.
struct Muc2VoiceMarks: View {
    let occupant: Muc2VoiceOccupant

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if occupant.hand {
                mark("hand.raised.fill", String(localized: "Muc2.voice.mark.hand", defaultValue: "Hand raised"))
            }
            if occupant.screen {
                KitTag(text: String(localized: "Muc2.voice.mark.live", defaultValue: "LIVE"), tint: SharedStyle.Colors.Status.red)
                    .accessibilityLabel(String(localized: "Muc2.voice.mark.screen", defaultValue: "Sharing the screen"))
            }
            if occupant.camera {
                mark("video.fill", String(localized: "Muc2.voice.mark.camera", defaultValue: "Camera on"))
            }
            if occupant.deafened {
                mark("speaker.slash.fill", String(localized: "Muc2.voice.mark.deafened", defaultValue: "Deafened"), byModerator: occupant.serverDeaf)
            } else if occupant.muted {
                mark("mic.slash.fill", String(localized: "Muc2.voice.mark.muted", defaultValue: "Muted"), byModerator: occupant.serverMute)
            }
        }
        .font(SharedStyle.Fonts.caption)
    }

    private func mark(_ systemImage: String, _ label: String, byModerator: Bool = false) -> some View {
        Image(systemName: systemImage)
            .foregroundStyle(byModerator ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
            .accessibilityLabel(label)
    }
}

/// A moderator's actions on a participant: the microphone, the camera or screen while they have one, deafening,
/// and on a stage speaker or audience.
@MainActor
enum Muc2VoiceModeration {
    static func entries(voice: Muc2VoiceStore, owner: BareJID, jid: String, occupant: Muc2VoiceOccupant, stage: Bool) -> [KitMenuEntry] {
        func item(_ id: String, _ title: String, _ systemImage: String, action: String, value: Bool, media: String? = nil) -> KitMenuEntry {
            .item(KitMenuItem(id: id, title: title, systemImage: systemImage) {
                Task { await voice.moderate(owner, jid, occupant: occupant, action: action, value: value, media: media) }
            })
        }
        var entries = [item(
            "mute",
            occupant.serverMute ? String(localized: "Muc2.voice.mod.unmute", defaultValue: "Unmute") : String(localized: "Muc2.voice.mod.mute", defaultValue: "Mute"),
            occupant.serverMute ? "mic" : "mic.slash", action: "server_mute", value: !occupant.serverMute
        )]
        if occupant.camera || occupant.serverMuteCamera {
            entries.append(item(
                "camera",
                occupant.serverMuteCamera
                    ? String(localized: "Muc2.voice.mod.allowCamera", defaultValue: "Allow camera")
                    : String(localized: "Muc2.voice.mod.stopCamera", defaultValue: "Stop camera"),
                "video.slash", action: "server_mute", value: !occupant.serverMuteCamera, media: "camera"
            ))
        }
        if occupant.screen || occupant.serverMuteScreen {
            entries.append(item(
                "screen",
                occupant.serverMuteScreen
                    ? String(localized: "Muc2.voice.mod.allowScreen", defaultValue: "Allow screen sharing")
                    : String(localized: "Muc2.voice.mod.stopScreen", defaultValue: "Stop screen sharing"),
                "rectangle.on.rectangle.slash", action: "server_mute", value: !occupant.serverMuteScreen, media: "screen"
            ))
        }
        entries.append(item(
            "deafen",
            occupant.serverDeaf ? String(localized: "Muc2.voice.mod.undeafen", defaultValue: "Undeafen") : String(localized: "Muc2.voice.mod.deafen", defaultValue: "Deafen"),
            occupant.serverDeaf ? "speaker.wave.2" : "speaker.slash", action: "server_deaf", value: !occupant.serverDeaf
        ))
        if stage {
            entries.append(item(
                "speaker",
                occupant.speaker ? String(localized: "Muc2.voice.mod.audience", defaultValue: "Move to audience") : String(localized: "Muc2.voice.mod.speaker", defaultValue: "Make speaker"),
                occupant.speaker ? "person.2" : "person.wave.2", action: "speaker", value: !occupant.speaker
            ))
        }
        return entries
    }
}
