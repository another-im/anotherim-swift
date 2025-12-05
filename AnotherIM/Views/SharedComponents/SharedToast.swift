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
        .background(
            RoundedRectangle(cornerRadius: UIConstants.bigCornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: UIConstants.bigCornerRadius, style: .continuous)
                        .fill(type.fillColor.opacity(0.6))
                )
                .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
                .shadow(color: Color.black.opacity(0.04), radius: 4, x: 0, y: 2)
        )
    }
}

// MARK: - Call Methods

@MainActor
extension Router {
    func showStatusToast(
        _ type: SharedStatusToast.ToastType
    ) {
        showModal(
            id: "statusToast",
            transition: .move(edge: .top).combined(with: .opacity),
            animation: .spring(response: 0.4, dampingFraction: 0.9, blendDuration: 0.0),
            alignment: .top,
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
