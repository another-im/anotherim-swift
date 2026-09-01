import SwiftfulRouting
import SwiftUI

struct InterfaceSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage("AppAppearance") private var appearance: AppAppearance = .system

    var body: some View {
        Form {
            Section {
                SharedListAttributedRow(
                    leadingItem: {
                        SharedSettingsItemSystemIcon(iconName: "swirl.circle.righthalf.filled")
                    },
                    title: String(localized: .preferencesInterfaceAppearanceHeader),
                    trailingItem: {
                        Picker("", selection: $appearance) {
                            ForEach(AppAppearance.allCases) { option in
                                Text(option.title)
                                    .tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                )
            }

            Section {
                settingsToggleRow(
                    icon: "character.cursor.ibeam",
                    title: String(localized: .preferencesInterfaceAutofocusHeader),
                    isOn: autofocusBinding
                )
            } footer: {
                Text(.preferencesInterfaceAutofocusFooter)
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsPreferencesInterface),
            subtitle: nil,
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

private extension InterfaceSettingsScreen {
    var autofocusBinding: Binding<Bool> {
        Binding(
            get: { env.interfaceSettings.chatAutofocus },
            set: { enabled in
                env.setChatAutofocusEnabled(enabled)
            }
        )
    }

    func settingsToggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        SharedListAttributedRow(
            leadingItem: {
                SharedSettingsItemSystemIcon(iconName: icon)
            },
            title: title,
            trailingItem: {
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .tint(SharedStyle.Colors.Elements.active)
            }
        )
    }
}
