import SwiftfulRouting
import SwiftUI

/// One account's security page (F1), reached from the account page: this
/// device's OMEMO keys and the account's other devices, the shared view the
/// chat's security sheet uses too, and the server certificates accepted for
/// the account.
struct AccountSecurityScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    let account: BareJID
    let isEnabled: Bool

    var body: some View {
        Form {
            if isEnabled {
                SharedOMEMOOwnDevicesView(env: env, owner: account)
            } else {
                SharedSection {
                    Text(.securityDevicesAccountDisabled)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            AccountCertificatesSection(env: env, account: account)
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Settings.Account.security", defaultValue: "Security"),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
    }
}
