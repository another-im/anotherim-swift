import SwiftUI

/// What a form sheet's bar offers on its right: Save, Create, Join...
struct SharedFormConfirm {
    let title: String
    var isEnabled = true
    let action: () -> Void
}

/// A sheet that asks for something: its title in the middle of the bar, Cancel on the left, the
/// confirming button on the right, the form, and under it what went wrong in red. The sheets built
/// with it differ only in their fields.
struct SharedFormSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// Cancel on the left; a sheet with nothing to give up leaves it out.
    var cancels = true
    var confirm: SharedFormConfirm?
    var error: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            Form {
                content()
                if let error {
                    SharedFormError(text: error)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if cancels {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(.globalCancel) { dismiss() }
                    }
                }
                if let confirm {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(confirm.title, action: confirm.action)
                            .disabled(!confirm.isEnabled)
                    }
                }
            }
        }
    }
}

/// What went wrong, under a form.
struct SharedFormError: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Status.red)
    }
}
