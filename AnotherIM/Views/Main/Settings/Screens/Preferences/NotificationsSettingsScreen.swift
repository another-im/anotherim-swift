import SwiftUI

struct NotificationsSettingsScreen: View {
    @Environment(\.router) var router

    @State private var allowNotifications: Bool = UserData.Preferences.Notifications.allowNotifications
    @State private var notificationPreview: NotificationPreview = UserData.Preferences.Notifications.notificationPreview

    var body: some View {
        // Content
        Form {
            Group {
                // Allow
                Section {
                    SharedSettingsRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "bell") },
                        title: L10n.Preferences.Notifications.allow,
                        trailingItem: {
                            SharedToggle(isOn: $allowNotifications)
                        })
                    .onChange(of: allowNotifications) { _, newValue in
                        UserData.Preferences.Notifications.allowNotifications = newValue

                        if newValue {
                            NotificationHelper.requestAuthorization { granted in
                                if !granted {
                                    allowNotifications = false
                                }
                            }
                        }
                    }
                }

                Section(
                    isExpanded: $allowNotifications
                ) {
                    SharedSettingsRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "text.bubble") },
                        title: L10n.Preferences.Notifications.DisplayMode.header,
                        trailingItem: {
                            SharedMenuPicker(selection: $notificationPreview, title: \.title)
                    })
                    .onChange(of: notificationPreview) { _, newValue in
                        UserData.Preferences.Notifications.notificationPreview = newValue
                    }
                } header: {
                    EmptyView()
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.Preferences.notifications)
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
