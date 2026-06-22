import SwiftfulRouting
import SwiftUI

// MARK: - Status Toast from router
@MainActor extension Router {
    func showStatusToast(_ type: SharedToast.ToastType) {
        showModal(
            id: "statusToast",
            transition: .move(edge: .top).combined(with: .opacity),
            animation: .spring(response: 0.4, dampingFraction: 0.9, blendDuration: 0.0),
            alignment: .top,
            backgroundColor: .clear,
            dismissOnBackgroundTap: true,
            ignoreSafeArea: false
        ) {
            SharedToast(type: type)
                .padding(UIConstants.Padding.default)
        }

        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type.feedback)

        Task {
            try? await Task.sleep(for: .seconds(3))
            dismissModal(id: "statusToast")
        }
    }
}

// MARK: - Toast View
struct SharedToast: View {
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

        var iconColor: Color {
            switch self {
            case .warning:
                Color.Rainbow.red800

            case .normal:
                Color.Material.Text.main
            }
        }

        var textColor: Color {
            Color.Material.Text.main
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

    let type: ToastType

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            Image(systemName: type.iconName)
                .foregroundStyle(type.iconColor)
                .font(.head2semibold)

            Text(type.title)
                .foregroundStyle(type.textColor)
                .font(.body2)

            Spacer()
        }
        .padding(24)
        .materialBackground()
    }
}
