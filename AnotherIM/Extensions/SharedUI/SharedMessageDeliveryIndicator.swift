import SwiftUI

struct SharedMessageDeliveryIndicator: View {
    let delivery: MessageDeliveryState
    let displayed: Bool
    let paleColor: Color
    let brightColor: Color

    init(
        delivery: MessageDeliveryState,
        displayed: Bool,
        paleColor: Color = SharedStyle.Colors.Text.sub,
        brightColor: Color = SharedStyle.Colors.Elements.active
    ) {
        self.delivery = delivery
        self.displayed = displayed
        self.paleColor = paleColor
        self.brightColor = brightColor
    }

    var body: some View {
        Group {
            if displayed {
                checkmarks(count: 2, color: brightColor)
            } else {
                switch delivery {
                case .pending:
                    ProgressView()
                        .controlSize(.mini)

                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(SharedStyle.Colors.Status.red)

                case .received:
                    EmptyView()

                case .sent, .archived:
                    checkmarks(count: 1, color: paleColor.opacity(0.55))

                case .delivered:
                    checkmarks(count: 2, color: paleColor.opacity(0.55))
                }
            }
        }
        .font(SharedStyle.Fonts.sub1)
        .accessibilityLabel(accessibilityLabel)
    }

    private func checkmarks(count: Int, color: Color) -> some View {
        HStack(spacing: -4) {
            ForEach(0 ..< count, id: \.self) { _ in
                Image(systemName: "checkmark")
            }
        }
        .foregroundStyle(color)
    }

    private var accessibilityLabel: String {
        if displayed {
            return String(localized: "ChatsList.Status.Delivery.displayed")
        }

        switch delivery {
        case .pending:
            return String(localized: .chatsListStatusDeliveryPending)

        case .sent, .archived:
            return String(localized: .chatsListStatusDeliverySent)

        case .delivered:
            return String(localized: .chatsListStatusDeliveryDelivered)

        case .failed:
            return String(localized: .chatsListStatusDeliveryFailed)

        case .received:
            return ""
        }
    }
}
