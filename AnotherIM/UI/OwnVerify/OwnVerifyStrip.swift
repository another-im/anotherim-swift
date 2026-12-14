import SwiftUI

/// Under the chat list's bar while a device of the account nobody decided about is online: which, Verify, and
/// the cross that hides it until the device is seen again.
struct OwnVerifyStrip: View {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var verify: OwnVerify
    @State private var error: String?

    var body: some View {
        if let reminder = verify.reminder, let first = reminder.devices.first {
            KitStrip {
                Image(systemName: "exclamationmark.shield")
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Status.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.title(reminder.devices.count))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    Text(error ?? Self.subtitle(reminder, accounts: env.accounts.count))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(error == nil ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Status.red)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button(String(localized: "OwnVerify.verify", defaultValue: "Verify")) {
                    start(reminder.account, device: first.device)
                }
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .buttonStyle(.plain)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                Button {
                    withAnimation(SharedStyle.Motion.bar) { verify.hide(reminder) }
                } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.footnote.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "OwnVerify.strip.hide", defaultValue: "Hide"))
            }
            .accessibilityIdentifier("chats.ownVerify")
        }
    }

    static func title(_ count: Int) -> String {
        count == 1
            ? String(localized: "OwnVerify.strip.one", defaultValue: "Unverified device")
            : String(localized: "OwnVerify.strip.many", defaultValue: "\(count) unverified devices")
    }

    /// the first device's name, and the account when there are several
    static func subtitle(_ reminder: OwnVerifyReminder, accounts: Int) -> String {
        guard let first = reminder.devices.first else { return "" }
        let name = OwnVerify.deviceName(first.label ?? "", device: first.device)
        let account = reminder.account.rawValue
        return accounts > 1 ? String(localized: "OwnVerify.strip.onAccount", defaultValue: "\(name) · \(account)") : name
    }

    private func start(_ account: BareJID, device: Int) {
        error = nil
        Task {
            do {
                try await verify.start(account, device: device)
            } catch {
                self.error = XMPPError.from(error).message
            }
        }
    }
}
