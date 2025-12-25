import SwiftUI
import SwiftfulRouting

// MARK: - Toast View

struct SharedStatusToast: View {
    let type: ToastType

    enum ToastType {
        case warning(title: String)
        case normal(iconName: String, title: String)

        var iconName: String {
            switch self {
            case .warning:
                "exclamationmark.triangle"

            case .normal(let iconName, _):
                iconName
            }
        }

        var title: String {
            switch self {
            case .warning(let title):
                title

            case .normal(_, let title):
                title
            }
        }

        var fillColor: Color {
            switch self {
            case .warning:
                Color.Rainbow.red800

            case .normal:
                Color.clear
            }
        }

        var foregroundColor: Color {
            switch self {
            case .warning:
                Color.Material.Text.primaryButton

            case .normal:
                Color.Material.Text.main
            }
        }

        var feedback: UINotificationFeedbackGenerator.FeedbackType {
            switch self {
            case .warning:
                .warning

            case .normal:
                .success
            }
        }
    }

    var body: some View {
        HStack(spacing: UIConstants.defaultSpacing) {
            Image(systemName: type.iconName)

            Text(type.title)

            Spacer()
        }
        .font(.body2)
        .foregroundStyle(type.foregroundColor)
        .padding(24)
        .materialBackground()
    }
}
