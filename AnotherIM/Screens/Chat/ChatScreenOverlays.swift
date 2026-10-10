import SwiftUI

/// Over the chat's history: the older page loading, or why it could not be
/// read with a retry.
struct ChatHistoryPill: View {
    @ObservedObject var viewModel: ChatViewModel

    var body: some View {
        if let error = viewModel.historyError {
            HStack(spacing: SharedStyle.Spacing.small) {
                Image(systemName: "exclamationmark.triangle")
                Text(error)
                    .lineLimit(1)
                Button(String(localized: .globalRetry), action: viewModel.retry)
                    .buttonStyle(.borderless)
            }
            .font(SharedStyle.Fonts.sub1)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Padding.medium)
            .padding(.vertical, 6)
            .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        } else if viewModel.isLoadingOlder, !viewModel.items.isEmpty {
            ProgressView()
                .controlSize(.small)
                .padding(8)
                .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        }
    }
}

/// The jump-to-latest button at the bottom right, over the composer.
struct ChatJumpButton: View {
    let bottomPadding: CGFloat
    let action: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button(action: action) {
                    Image(systemName: "arrow.down")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: 44, height: 44)
                        .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
                }
                .padding(.trailing, SharedStyle.Padding.medium)
                .padding(.bottom, bottomPadding)
            }
        }
    }
}

/// The occupant a sheet is about.
struct OccupantReference: Identifiable, Equatable {
    let nick: String
    var id: String { nick }
}
