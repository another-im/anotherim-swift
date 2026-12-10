import SwiftUI

extension View {
    /// A sheet's bar: the title centred, the cross that closes it at the leading edge (style guide 4в12, the modal
    /// bar note of 2026-11-17), an action at the trailing edge when there is one.
    func kitSheetBar<Trailing: View>(
        _ title: String,
        subtitle: String? = nil,
        close: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) -> some View {
        kitBar(
            background: .bar,
            leading: { KitCloseButton(action: close) },
            title: { KitBarTitle(title: title, subtitle: subtitle) },
            trailing: trailing
        )
    }
}

/// The cross at a sheet's or a viewer's leading edge.
struct KitCloseButton: View {
    var tint: Color = SharedStyle.Colors.Elements.active
    let action: () -> Void

    var body: some View {
        KitBarButton(systemImage: "xmark", label: String(localized: "Kit.close", defaultValue: "Close"), tint: tint, action: action)
            .accessibilityIdentifier("kit.close")
    }
}

/// A form in a sheet: its title, Cancel at the leading edge, the confirming word at the trailing edge (bold, red when
/// it destroys, off until the form allows it, a spinner while it works), and a red line under the form for an error.
struct KitFormSheet<Content: View>: View {
    let title: String
    let confirmTitle: String
    var canConfirm = true
    var isDestructive = false
    var isWorking = false
    var error: String?
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            Form {
                content()
                if let error, !error.isEmpty {
                    Section {
                        KitFormError(text: error)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button(confirmTitle, role: isDestructive ? .destructive : nil, action: onConfirm)
                            .fontWeight(.semibold)
                            .tint(isDestructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Elements.active)
                            .disabled(!canConfirm)
                    }
                }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
    }
}

/// An error under a form: red, the words wrapping.
struct KitFormError: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Status.red)
            .accessibilityAddTraits(.isStaticText)
    }
}
