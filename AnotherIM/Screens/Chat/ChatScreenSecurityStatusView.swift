import SwiftUI

/// The line under the header while the chat is not encrypted (the composer
/// padlock is the switch; this only says so and opens the keys). Drawn only
/// once the state is known, as the Qt client does (F2).
struct ChatScreenSecurityStatusView: View {
    /// `nil` while `omemo isEnabled` has not answered.
    let isEncrypted: Bool?
    let action: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Spacer()
            if isEncrypted == nil {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(SharedStyle.Fonts.body3)
            }

            Text(text)
                .font(SharedStyle.Fonts.body3)

            Image(systemName: "chevron.down")
                .font(SharedStyle.Fonts.sub1)
            Spacer()
        }
        .foregroundStyle(SharedStyle.Colors.Shape.black)
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.medium)
        .background(color.opacity(0.3))
        .contentShape(Rectangle())
        .onTapGesture {
            action()
        }
    }

    private var iconName: String {
        isEncrypted == true ? "lock.fill" : "lock.open"
    }

    private var text: String {
        switch isEncrypted {
        case nil:
            return String(localized: .omemoSyncStateLoading)

        case true?:
            return String(localized: .omemoPolicyEncrypted)

        case false?:
            return String(localized: .omemoPolicyDisabledThis)
        }
    }

    private var color: Color {
        switch isEncrypted {
        case nil:
            return SharedStyle.Colors.Status.yellow

        case true?:
            return SharedStyle.Colors.Status.green

        case false?:
            return SharedStyle.Colors.Status.red
        }
    }
}
