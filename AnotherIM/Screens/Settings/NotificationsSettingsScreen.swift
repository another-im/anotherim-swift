import SwiftUI
import UIKit

/// Notifications, a category of its own (anotherim-js "Calls and notifications"): mute all, and the
/// system's own switches for this app
struct NotificationsSettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Form {
            SharedSection {
                muteAllRow
                SharedListAttributedRow(
                    iconName: "apple.logo",
                    title: String(localized: .settingsGeneralIos),
                    actionIconType: .outside,
                    action: {
                        guard let url = UIApplication.settingsURL() else { return }
                        Task { await UIApplication.shared.open(url) }
                    }
                )
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: SettingsTitle.notifications,
            subtitle: nil,
            leading: {
                PageBackButton()
            }
        )
    }
}

private extension NotificationsSettingsScreen {
    /// Mute all: every chat's notice silent on this device, for the same
    /// spans as one chat's Mute, or Unmute all while it holds.
    var muteAllRow: some View {
        Menu {
            if env.isAllMuted {
                Button(
                    String(localized: "Settings.General.unmuteAll", defaultValue: "Unmute all chats"),
                    systemImage: "bell"
                ) {
                    env.setMuteAll(nil)
                }
            } else {
                ForEach(MuteChoice.all) { choice in
                    Button(choice.title) {
                        env.setMuteAll(choice)
                    }
                }
            }
        } label: {
            // Read again each minute, so a span that ran out shows Off.
            TimelineView(.everyMinute) { _ in
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: env.isAllMuted ? "bell.slash" : "bell") },
                    title: String(localized: "Settings.General.muteAll", defaultValue: "Mute all chats"),
                    trailingItem: {
                        Text(muteAllStatus)
                            .font(SharedStyle.Fonts.callout)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.muteAll")
    }

    /// Off, for ever, or until when: today's time alone, a later day's date too.
    var muteAllStatus: String {
        guard env.isAllMuted else {
            return String(localized: "Settings.General.muteAll.off", defaultValue: "Off")
        }
        guard let until = env.allMutedUntil else {
            return String(localized: "Chat.mute.forever", defaultValue: "Forever")
        }
        let time = Calendar.current.isDateInToday(until)
            ? until.formatted(date: .omitted, time: .shortened)
            : until.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Settings.General.muteAll.until", defaultValue: "Until \(time)")
    }
}
