import SwiftUI

struct InterfaceSettingsScreen: View {
    @Environment(\.router) var router

    @AppStorage("AppAppearance") var appAppearance: AppAppearance = .system

    @State private var linkPreviewAllowed: Bool = UserData.Preferences.Interface.linkPreviewAllowed
    @State private var useSafari: Bool = UserData.Preferences.Interface.openLinkInSafari
    @State private var autofocusAllowed: Bool = UserData.Preferences.Interface.chatAutofocusAllowed

    var body: some View {
        VStack {
            // Content
            Form {
                Group {
                    Section {
                        SharedSettingsRow(
                            leadingItem: { SharedSettingsItemSystemIcon(iconName: "swirl.circle.righthalf.filled") },
                            title: L10n.Preferences.Interface.Appearance.header,
                            trailingItem: {
                                SharedMenuPicker(selection: $appAppearance, title: \.title)
                            })
                    }

                    Section {
                        SharedSettingsRow(
                            leadingItem: { SharedSettingsItemSystemIcon(iconName: "link") },
                            title: L10n.Preferences.Interface.linkPreview,
                            trailingItem: {
                                SharedToggle(isOn: $linkPreviewAllowed)
                            })
                        .onChange(of: linkPreviewAllowed) { _, newValue in
                            UserData.Preferences.Interface.linkPreviewAllowed = newValue
                        }

                        SharedSettingsRow(
                            leadingItem: { SharedSettingsItemSystemIcon(iconName: "safari") },
                            title: L10n.Preferences.Interface.useSafari,
                            trailingItem: {
                                SharedToggle(isOn: $useSafari)
                            })
                        .onChange(of: useSafari) { _, newValue in
                            UserData.Preferences.Interface.openLinkInSafari = newValue
                        }
                    }

                    Section {
                        SharedSettingsRow(
                            leadingItem: { SharedSettingsItemSystemIcon(iconName: "character.cursor.ibeam") },
                            title: L10n.Preferences.Interface.Autofocus.header,
                            trailingItem: {
                                SharedToggle(isOn: $autofocusAllowed)
                            })
                        .onChange(of: autofocusAllowed) { _, newValue in
                            UserData.Preferences.Interface.chatAutofocusAllowed = newValue
                        }
                    } footer: {
                        Text(L10n.Preferences.Interface.Autofocus.footer)
                            .font(.body3)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.Preferences.interface)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: { router.dismissScreen() }
                )
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
