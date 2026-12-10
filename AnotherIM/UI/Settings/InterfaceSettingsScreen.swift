import SwiftfulRouting
import SwiftUI

/// Appearance (once Interface): the theme and the accent, the text size on a slider of steps with our own message
/// drawn at it on the chat's ground, the keys in a chat as it opens, and text formatting in bubbles. Send with a Double
/// Enter (plan item 54) has no setting on this base yet.
struct InterfaceSettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage("AppAppearance") private var appearance: AppAppearance = .system
    @AppStorage(AppAccent.defaultsKey) private var accent: AppAccent = .blue
    /// XEP-0393 styling drawn in the bubbles (`MessageStyling`), on by default
    @AppStorage(MessageStyling.defaultsKey) private var messageStyling = true

    var body: some View {
        KitForm {
            Section {
                KitPickerRow(
                    title: String(localized: .preferencesInterfaceAppearanceHeader),
                    value: appearance.title,
                    selection: $appearance,
                    leading: { SettingsIcon.theme.tile },
                    options: {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                )
                accentRow
            }
            textSizeSection
            KitSection(note: String(localized: .preferencesInterfaceAutofocusFooter)) {
                SettingsToggleRow(icon: .autofocus, title: String(localized: .preferencesInterfaceAutofocusHeader), isOn: Binding(
                    get: { env.interfaceSettings.chatAutofocus },
                    set: { env.setChatAutofocusEnabled($0) }
                ))
            }
            Section {
                SettingsToggleRow(icon: .styling, title: String(localized: .preferencesInterfaceMessageStylingHeader), isOn: Binding(
                    get: { messageStyling },
                    set: { on in Task { await env.setMessageStyling(on) } }
                ))
                    .accessibilityIdentifier("settings.messageStyling")
            }
            #if targetEnvironment(macCatalyst)
            Section {
                SettingsToggleRow(icon: .menuBar, title: String(localized: "Settings.General.menuBarIcon", defaultValue: "Show icon in the menu bar"), isOn: Binding(
                    get: { env.showsMenuBarIcon },
                    set: { env.setMenuBarIconShown($0) }
                ))
            }
            #endif
        }
        .settingsPage(SettingsPage.appearance.title)
    }
}

private extension InterfaceSettingsScreen {
    /// the seven presets as swatches in their tone for this theme under the row, the one in force ringed
    /// (accent presets note, 2026-12-02)
    var accentRow: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            KitRow(title: String(localized: "Settings.accent", defaultValue: "Accent"), value: accent.title, leading: { SettingsIcon.accent.tile }, trailing: { EmptyView() })
            HStack(spacing: 0) {
                ForEach(AppAccent.allCases) { preset in
                    AccentSwatch(preset: preset, isSelected: preset == accent) {
                        accent = preset
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// a few steps between a small and a big letter, the value, and our own message drawn at it
    var textSizeSection: some View {
        KitSection(note: String(localized: .preferencesInterfaceTextSizeFooter)) {
            KitRow(title: String(localized: .preferencesInterfaceTextSizeHeader), value: textSizeValue, leading: { SettingsIcon.textSize.tile }, trailing: { EmptyView() })
            HStack(spacing: SharedStyle.Space.x12) {
                Image(systemName: "textformat.size.smaller")
                    .font(SharedStyle.Fonts.caption)
                    .accessibilityHidden(true)
                Slider(value: textSizeIndexBinding, in: 0 ... Double(TextScale.steps.count - 1), step: 1) {
                    Text(.preferencesInterfaceTextSizeHeader)
                }
                .tint(SharedStyle.Colors.Elements.active)
                .accessibilityValue(textSizeValue)
                .accessibilityIdentifier("settings.textSize")
                Image(systemName: "textformat.size.larger")
                    .font(SharedStyle.Fonts.title3)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            preview
        }
    }

    /// our own bubble at the size picked, on the chat's ground (plan item 48)
    var preview: some View {
        HStack(alignment: .lastTextBaseline, spacing: SharedStyle.Space.x6) {
            Text(.preferencesInterfaceTextSizePreview)
                .font(SharedStyle.Fonts.messageText)
                .foregroundStyle(SharedStyle.Colors.Chat.outboundAttr)
            Text(Date.now, style: .time)
                .font(SharedStyle.Fonts.messageMeta)
                .foregroundStyle(SharedStyle.Colors.Chat.outboundAttr.opacity(0.7))
        }
        .padding(.horizontal, SharedStyle.Bubble.side)
        .padding(.top, SharedStyle.Bubble.top)
        .padding(.bottom, SharedStyle.Bubble.gap)
        .background(
            LinearGradient(
                colors: [SharedStyle.Colors.Chat.outboundStartGradient, SharedStyle.Colors.Chat.outboundEndGradient],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: SharedStyle.Radius.bubble, style: .continuous)
        )
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, SharedStyle.Space.x8)
        .listRowBackground(SharedStyle.Colors.ChatBackground.base)
        .accessibilityElement(children: .combine)
    }

    /// "Default", else the step as a share of it
    var textSizeValue: String {
        let step = env.interfaceSettings.textSize
        if step == TextScale.defaultStep {
            return String(localized: .preferencesInterfaceTextSizeDefault)
        }
        return (step as Double).formatted(.percent.precision(.fractionLength(0)))
    }

    var textSizeIndexBinding: Binding<Double> {
        Binding(
            get: {
                Double(TextScale.steps.firstIndex(of: env.interfaceSettings.textSize) ?? TextScale.steps.firstIndex(of: TextScale.defaultStep) ?? 0)
            },
            set: { index in
                let position = min(max(Int(index.rounded()), 0), TextScale.steps.count - 1)
                env.setTextSize(TextScale.steps[position])
            }
        )
    }
}

/// One accent's swatch: a disc in the preset's tone for the theme in force, ringed while it is the one picked; the
/// whole column of the row pressed.
private struct AccentSwatch: View {
    let preset: AppAccent
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let side = SharedStyle.Fonts.element(22)
        Button(action: action) {
            Circle()
                .fill(SharedStyle.Colors.Elements.active)
                .environment(\.appAccent, preset)
                .frame(width: side, height: side)
                .padding(SharedStyle.Space.x4)
                .overlay {
                    Circle().strokeBorder(isSelected ? SharedStyle.Colors.Text.main : .clear, lineWidth: 2)
                }
                .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(preset.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Data and storage (once Attachments): media downloaded by itself and the files' access from the Files app, and
/// the largest a download may be on Wi-Fi and on cellular, off while automatic download is.
struct AttachmentsSettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        KitForm {
            KitSection(title: String(localized: .preferencesAttachmentsMediaHeader)) {
                SettingsToggleRow(icon: .autodownload, title: String(localized: .preferencesAttachmentsMediaAutodownload), isOn: Binding(
                    get: { env.attachmentSettings.automaticDownload },
                    set: { on in Task { await env.setAttachmentAutomaticDownloadEnabled(on) } }
                ))
                SettingsToggleRow(icon: .files, title: String(localized: .preferencesAttachmentsMediaAccessFromFiles), isOn: Binding(
                    get: { env.attachmentSettings.accessFromFiles },
                    set: { env.setAttachmentAccessFromFilesEnabled($0) }
                ))
            }
            KitSection(title: String(localized: .preferencesAttachmentsLimitsHeader)) {
                limitRow(icon: .wifi, title: String(localized: .preferencesAttachmentsLimitsWifi), value: Binding(
                    get: { Double(env.attachmentSettings.wifiLimitMegabytes) },
                    set: { value in Task { await env.setAttachmentWifiDownloadLimit(Int(value.rounded())) } }
                ))
                limitRow(icon: .cellular, title: String(localized: .preferencesAttachmentsLimitsCellular), value: Binding(
                    get: { Double(env.attachmentSettings.cellularLimitMegabytes) },
                    set: { value in Task { await env.setAttachmentCellularDownloadLimit(Int(value.rounded())) } }
                ))
            }
            .disabled(!env.attachmentSettings.automaticDownload)
        }
        .settingsPage(SettingsPage.storage.title)
    }

    private func limitRow(icon: SettingsIcon, title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            KitRow(title: title, value: String(localized: .preferencesAttachmentsLimitsMb("\(Int(value.wrappedValue))")), leading: { icon.tile }, trailing: { EmptyView() })
            Slider(
                value: value,
                in: Double(AppAttachmentSettings.minimumLimitMegabytes) ... Double(AppAttachmentSettings.maximumLimitMegabytes),
                step: 1
            ) {
                Text(title)
            }
            .tint(SharedStyle.Colors.Elements.active)
        }
    }
}
