import SwiftUI

/// The delivery glyph of an outgoing row, from the wire's `server_status`
/// (`pending`, `sent`, `delivered`, `read`, `failed`, `""`) and
/// `remote_status` (the peer's receipt / displayed marker, when it names one).
struct SharedMessageDeliveryIndicator: View {
    let serverStatus: String
    let remoteStatus: String
    let paleColor: Color
    let brightColor: Color

    init(
        serverStatus: String,
        remoteStatus: String = "",
        paleColor: Color = SharedStyle.Colors.Text.sub,
        brightColor: Color = SharedStyle.Colors.Elements.active
    ) {
        self.serverStatus = serverStatus
        self.remoteStatus = remoteStatus
        self.paleColor = paleColor
        self.brightColor = brightColor
    }

    /// The row's standing, the peer's word winning over the server's.
    private var phase: Phase {
        if serverStatus == "failed" { return .failed }
        if remoteStatus == "read" || remoteStatus == "displayed" || serverStatus == "read" { return .read }
        if remoteStatus == "delivered" || remoteStatus == "received" || serverStatus == "delivered" { return .delivered }
        if serverStatus == "pending" { return .pending }
        return .sent
    }

    private enum Phase {
        case pending
        case sent
        case delivered
        case read
        case failed
    }

    var body: some View {
        Group {
            switch phase {
            case .pending:
                ProgressView()
                    .controlSize(.mini)

            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(SharedStyle.Colors.Status.red)

            case .sent:
                checkmarks(count: 1, color: paleColor.opacity(0.55))

            case .delivered:
                checkmarks(count: 2, color: paleColor.opacity(0.55))

            // A third tick for read (the user, 2026-11-10: delivered and read
            // were the same pair, told apart only by a shade).
            case .read:
                checkmarks(count: 3, color: brightColor)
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
        switch phase {
        case .pending:
            return String(localized: .chatsListStatusDeliveryPending)

        case .sent:
            return String(localized: .chatsListStatusDeliverySent)

        case .delivered:
            return String(localized: .chatsListStatusDeliveryDelivered)

        case .read:
            return String(localized: "ChatsList.Status.Delivery.displayed")

        case .failed:
            return String(localized: .chatsListStatusDeliveryFailed)
        }
    }
}
