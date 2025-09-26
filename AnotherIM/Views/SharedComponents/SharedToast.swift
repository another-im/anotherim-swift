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
                Color.Material.Shape.black
            }
        }

        var foregroundColor: Color {
            switch self {
            case .warning:
                Color.Material.Text.primaryButton

            case .normal:
                Color.Material.Text.white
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
        .padding(UIConstants.defaultPadding)
        .background(
            RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius, style: .continuous)
                        .fill(type.fillColor.opacity(0.6))
                )
        )
    }
}

// MARK: - Call Methods

@MainActor
extension Router {
    func showStatusToast(
        _ type: SharedStatusToast.ToastType,
    ) {
        showModal(
            id: "statusToast",
            transition: .move(edge: .bottom).combined(with: .opacity),
            animation: .spring(response: 0.4, dampingFraction: 0.9, blendDuration: 0.0),
            alignment: .bottom,
            backgroundColor: .clear,
            dismissOnBackgroundTap: true,
            ignoreSafeArea: false,
            destination: {
                SharedStatusToast(type: type)
                    .padding(UIConstants.defaultPadding)
            }
        )

        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type.feedback)

        Task {
            try? await Task.sleep(for: .seconds(3))
            dismissModal(id: "statusToast")
        }
    }
}
