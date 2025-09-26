import SwiftUI

struct AttachmentsSettingsScreen: View {
    @Environment(\.router) var router

    @State private var mediaAutodownload: Bool = UserData.Preferences.Attachments.mediaAutodownload
    @State private var accessMediaFromFiles: Bool = UserData.Preferences.Attachments.accessMediaFromFiles

    @State private var fileLimitForWifi: Double = Double(UserData.Preferences.Attachments.fileLimitForWifi)
    @State private var fileLimitForMobileData: Double = Double(UserData.Preferences.Attachments.fileLimitForMobileData)

    @State private var sendOriginalImages: Bool = UserData.Preferences.Attachments.sendOriginalImages
    @State private var jpegQuality: Double = Double(UserData.Preferences.Attachments.jpegQuality)

    var body: some View {
        // Content
        Form {
            Group {
                // Media
                Section(
                    header: Text(L10n.Preferences.Attachments.Media.header)
                ) {
                    SharedSettingsRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "square.and.arrow.down.on.square") },
                        title: L10n.Preferences.Attachments.Media.autodownload,
                        trailingItem: {
                            SharedToggle(isOn: $mediaAutodownload)
                    })
                    .onChange(of: mediaAutodownload) { _, newValue in
                        UserData.Preferences.Attachments.mediaAutodownload = newValue
                    }

                    SharedSettingsRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "folder") },
                        title: L10n.Preferences.Attachments.Media.accessFromFiles,
                        trailingItem: {
                            SharedToggle(isOn: $accessMediaFromFiles)
                    })
                    .onChange(of: accessMediaFromFiles) { _, newValue in
                        UserData.Preferences.Attachments.accessMediaFromFiles = newValue
                    }
                }

                // Limits
                Section(
                    header: Text(L10n.Preferences.Attachments.Limits.header)
                ) {
                    sliderSetting(
                        leadingIconName: "wifi",
                        title: L10n.Preferences.Attachments.Limits.wifi,
                        trailingValue: L10n.Preferences.Attachments.Limits.mb(Int(fileLimitForWifi)),
                        sliderValue: $fileLimitForWifi,
                        range: 1...100,
                        minimumValue: L10n.Preferences.Attachments.Limits.mb(1),
                        maximumValue: L10n.Preferences.Attachments.Limits.mb(100)
                    )
                    .onChange(of: fileLimitForWifi) { _, newValue in
                        UserData.Preferences.Attachments.fileLimitForWifi = Int(newValue)
                    }

                    sliderSetting(
                        leadingIconName: "antenna.radiowaves.left.and.right",
                        title: L10n.Preferences.Attachments.Limits.cellular,
                        trailingValue: L10n.Preferences.Attachments.Limits.mb(Int(fileLimitForMobileData)),
                        sliderValue: $fileLimitForMobileData,
                        range: 1...100,
                        minimumValue: L10n.Preferences.Attachments.Limits.mb(1),
                        maximumValue: L10n.Preferences.Attachments.Limits.mb(100)
                    )
                    .onChange(of: fileLimitForMobileData) { _, newValue in
                        UserData.Preferences.Attachments.fileLimitForMobileData = Int(newValue)
                    }
                }

                // Images
                Section(
                    header: Text(L10n.Preferences.Attachments.Images.header)
                ) {
                    SharedSettingsRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "photo") },
                        title: L10n.Preferences.Attachments.Images.original,
                        trailingItem: {
                            SharedToggle(isOn: $sendOriginalImages)
                    })
                    .onChange(of: sendOriginalImages) { _, newValue in
                        UserData.Preferences.Attachments.sendOriginalImages = newValue
                    }

                    sliderSetting(
                        leadingIconName: "sparkles",
                        title: L10n.Preferences.Attachments.Images.jpegQuality,
                        trailingValue: L10n.Preferences.Attachments.Images.percent(Int(jpegQuality)),
                        sliderValue: $jpegQuality,
                        range: 33...100,
                        minimumValue: L10n.Preferences.Attachments.Images.percent(33),
                        maximumValue: L10n.Preferences.Attachments.Images.percent(100)
                    )
                    .onChange(of: jpegQuality) { _, newValue in
                        UserData.Preferences.Attachments.jpegQuality = Int(newValue)
                    }
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.Preferences.attachments)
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

    @ViewBuilder
    private func sliderSetting(
        leadingIconName: String,
        title: String,
        trailingValue: String,
        sliderValue: Binding<Double>,
        range: ClosedRange<Double>,
        minimumValue: String,
        maximumValue: String
    ) -> some View {
        VStack {
            SharedSettingsRow(
                leadingItem: { SharedSettingsItemSystemIcon(iconName: leadingIconName) },
                title: title,
                trailingItem: {
                    Text(trailingValue)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.sub)
            })

            Slider(
                value: sliderValue,
                in: range,
                step: 1
            ) {
                EmptyView()
            } minimumValueLabel: {
                Text(minimumValue)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
            } maximumValueLabel: {
                Text(maximumValue)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
            }
        }
    }
}
