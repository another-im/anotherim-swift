import SwiftUI
import UIKit

/// A new password, typed twice: for the XEP-0077 change at the server and
/// for the copy this device keeps.
struct AccountPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""

    let title: String
    let footer: String?
    let submit: (String) -> Void

    init(title: String, footer: String? = nil, submit: @escaping (String) -> Void) {
        self.title = title
        self.footer = footer
        self.submit = submit
    }

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    SecureField(String(localized: .settingsAccountPasswordNew), text: $password)
                        .textContentType(.newPassword)
                    SecureField(String(localized: .settingsAccountPasswordConfirm), text: $confirmation)
                        .textContentType(.newPassword)
                } footer: {
                    if !confirmation.isEmpty, password != confirmation {
                        Text(.settingsAccountPasswordMismatch)
                            .foregroundStyle(.red)
                    } else if let footer {
                        Text(footer)
                    }
                }

                SharedSection {
                    Button(.settingsAccountPasswordAction) {
                        submit(password)
                    }
                    .disabled(password.isEmpty || password != confirmation)

                    Button(.globalCancel, role: .cancel) {
                        dismiss()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// The WebSocket endpoint of an account (`account set {acc, websocket_url}`);
/// empty means TCP. Takes effect at the next connect.
struct AccountEndpointSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: String

    let error: (String) -> String?
    let submit: (String) -> Void

    init(current: String, error: @escaping (String) -> String?, submit: @escaping (String) -> Void) {
        _value = State(initialValue: current)
        self.error = error
        self.submit = submit
    }

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    TextField(
                        String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"),
                        text: $value
                    )
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } footer: {
                    if let message = error(value) {
                        Text(message)
                            .foregroundStyle(.red)
                    } else {
                        Text(String(
                            localized: "Settings.Account.websocketUrl.footer",
                            defaultValue: "Empty: connects over TCP. Applies at the next connect"
                        ))
                    }
                }

                SharedSection {
                    Button(.globalSave) {
                        submit(value.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .disabled(error(value) != nil)

                    Button(.globalCancel, role: .cancel) {
                        dismiss()
                    }
                }
            }
            .navigationTitle(String(localized: "Settings.Account.websocketUrl", defaultValue: "WebSocket URL"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
