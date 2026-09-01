import SwiftfulRouting
import SwiftUI

struct AttachmentsSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Form {
            mediaSection
            limitsSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsPreferencesAttachments),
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

private extension AttachmentsSettingsScreen {
    var mediaSection: some View {
        Section(.preferencesAttachmentsMediaHeader) {
            settingsToggleRow(
                icon: "square.and.arrow.down.on.square",
                title: String(localized: .preferencesAttachmentsMediaAutodownload),
                isOn: automaticDownloadBinding
            )

            settingsToggleRow(
                icon: "folder",
                title: String(localized: .preferencesAttachmentsMediaAccessFromFiles),
                isOn: accessFromFilesBinding
            )
        }
    }

    var limitsSection: some View {
        Section(.preferencesAttachmentsLimitsHeader) {
            limitRow(
                icon: "wifi",
                title: String(localized: .preferencesAttachmentsLimitsWifi),
                value: wifiLimitBinding
            )

            limitRow(
                icon: "antenna.radiowaves.left.and.right",
                title: String(localized: .preferencesAttachmentsLimitsCellular),
                value: cellularLimitBinding
            )
        }
        .disabled(!env.attachmentSettings.automaticDownload)
    }

    var automaticDownloadBinding: Binding<Bool> {
        Binding(
            get: { env.attachmentSettings.automaticDownload },
            set: { enabled in
                Task {
                    await env.setAttachmentAutomaticDownloadEnabled(enabled)
                }
            }
        )
    }

    var accessFromFilesBinding: Binding<Bool> {
        Binding(
            get: { env.attachmentSettings.accessFromFiles },
            set: { enabled in
                env.setAttachmentAccessFromFilesEnabled(enabled)
            }
        )
    }

    var wifiLimitBinding: Binding<Double> {
        Binding(
            get: { Double(env.attachmentSettings.wifiLimitMegabytes) },
            set: { value in
                Task {
                    await env.setAttachmentWifiDownloadLimit(Int(value.rounded()))
                }
            }
        )
    }

    var cellularLimitBinding: Binding<Double> {
        Binding(
            get: { Double(env.attachmentSettings.cellularLimitMegabytes) },
            set: { value in
                Task {
                    await env.setAttachmentCellularDownloadLimit(Int(value.rounded()))
                }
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

    func limitRow(icon: String, title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: icon)
                },
                title: title,
                trailingItem: {
                    Text(.preferencesAttachmentsLimitsMb("\(Int(value.wrappedValue))"))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            )

            Slider(
                value: value,
                in: Double(AppAttachmentSettings.minimumLimitMegabytes) ... Double(
                    AppAttachmentSettings.maximumLimitMegabytes
                ),
                step: 1
            )
            .tint(SharedStyle.Colors.Elements.active)
        }
    }
}
