import AnotherDesign
import SwiftUI

/// A strip on glass with what the screen needs the user to know or decide:
/// a pinned message, a contact request, no encryption, keys to check, why
/// they cannot write here.
public struct Banner<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: Text?
    let message: Text
    let actions: Actions
    let onClose: (() -> Void)?

    public init(
        _ message: Text, title: Text? = nil, symbol: String, tint: Color = .accent,
        onClose: (() -> Void)? = nil, @ViewBuilder actions: () -> Actions
    ) {
        (self.message, self.title, self.symbol, self.tint, self.onClose, self.actions) = (message, title, symbol, tint, onClose, actions())
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Space.medium) {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: Space.tight) {
                title?.font(.subheadline.weight(.semibold))
                message.font(.subheadline).foregroundStyle(title == nil ? .primary : .secondary)
                actions.controlSize(.small)
            }
            Spacer(minLength: 0)
            if let onClose {
                Button(action: onClose) { Label { Text("Close", bundle: .module) } icon: { Image(systemName: "xmark") } }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }
        }
        .padding(Space.medium)
        .anotherGlass(in: .rect(cornerRadius: 16))
    }
}

public extension Banner where Actions == EmptyView {
    init(_ message: Text, title: Text? = nil, symbol: String, tint: Color = .accent, onClose: (() -> Void)? = nil) {
        self.init(message, title: title, symbol: symbol, tint: tint, onClose: onClose) { EmptyView() }
    }
}
