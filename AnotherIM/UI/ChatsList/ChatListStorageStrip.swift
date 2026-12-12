import SwiftUI

/// While an account's store does its one-time work after an update, a strip under the list's bar says so with
/// how far it has gone: the history and search are not whole until it ends.
struct ChatListStorageStrip: View {
    @ObservedObject var notices: StorageNotices

    var body: some View {
        if notices.isUpgrading {
            KitStrip {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(localized: "ChatsList.storage.upgrading", defaultValue: "Updating the message store"))
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                        Spacer(minLength: SharedStyle.Space.x8)
                        Text(notices.upgradeFraction.formatted(.percent.precision(.fractionLength(0))))
                            .font(SharedStyle.Fonts.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    ProgressView(value: notices.upgradeFraction)
                        .tint(SharedStyle.Colors.Elements.active)
                    Text(String(localized: "ChatsList.storage.upgradingNote", defaultValue: "Messages and search come back as it finishes"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("chats.storage.upgrading")
        }
    }
}
