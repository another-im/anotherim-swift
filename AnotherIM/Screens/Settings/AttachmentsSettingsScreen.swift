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
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Preferences.attachments,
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
        Section(L10n.Preferences.Attachments.Media.header) {
            settingsToggleRow(
                icon: "square.and.arrow.down.on.square",
                title: L10n.Preferences.Attachments.Media.autodownload,
                isOn: automaticDownloadBinding
            )

            settingsToggleRow(
                icon: "folder",
                title: L10n.Preferences.Attachments.Media.accessFromFiles,
                isOn: accessFromFilesBinding
            )
        }
    }

    var limitsSection: some View {
        Section(L10n.Preferences.Attachments.Limits.header) {
            limitRow(
                icon: "wifi",
                title: L10n.Preferences.Attachments.Limits.wifi,
                value: wifiLimitBinding
            )

            limitRow(
                icon: "antenna.radiowaves.left.and.right",
                title: L10n.Preferences.Attachments.Limits.cellular,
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
                    .tint(Color.Material.Elements.active)
            }
        )
    }

    func limitRow(icon: String, title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: icon)
                },
                title: title,
                trailingItem: {
                    Text(L10n.Preferences.Attachments.Limits.mb(Int(value.wrappedValue)))
                        .foregroundStyle(Color.Material.Text.sub)
                }
            )

            Slider(
                value: value,
                in: Double(AppAttachmentSettings.minimumLimitMegabytes) ... Double(
                    AppAttachmentSettings.maximumLimitMegabytes
                ),
                step: 1
            )
            .tint(Color.Material.Elements.active)
        }
    }
}
