import SwiftUI

struct ChatScreenSecurityStatusView: View {
    let securityStatus: ChatSecurityStatus

    var body: some View {
        VStack {
            HStack {
                Image(systemName: iconName)
                    .foregroundStyle(Color.Material.Shape.black)
                    .font(.body3)
                Text(text)
                    .font(.body3)
            }
            .padding(.horizontal, UIConstants.Padding.default)
        }
        .padding(.vertical, UIConstants.Padding.medium)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.3))
    }

    private var iconName: String {
        switch securityStatus {
        case .syncing, .settingUp: "arrow.circlepath"
        case .plaintextByPolicy, .plaintextFallback: "lock.open"
        case .unavailable, .failed: "lock.slash"
        case .reviewKeys: "lock.trianglebadge.exclamationmark"
        }
    }

    private var text: String {
        switch securityStatus {
        case .syncing, .settingUp: "Encryption keys syncronization..."
        case .plaintextByPolicy, .plaintextFallback: "Encryption is off"
        case .unavailable, .failed: "Encryption is unavailable"
        case .reviewKeys: "Review encryption keys!"
        }
    }

    private var color: Color {
        switch securityStatus {
        case .syncing, .settingUp: Color.Rainbow.yellowDark500
        case .plaintextByPolicy, .plaintextFallback: Color.Rainbow.red800
        case .unavailable, .failed: Color.Rainbow.red800
        case .reviewKeys: Color.Rainbow.orangeDark800
        }
    }
}
