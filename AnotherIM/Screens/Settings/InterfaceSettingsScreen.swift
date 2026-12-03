import SwiftfulRouting
import SwiftUI

struct InterfaceSettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system
    @AppStorage(AppAccent.defaultsKey) private var accent: AppAccent = .blue
    /// XEP-0393 styling drawn in the bubbles (`MessageStyling`), on by default.
    @AppStorage(MessageStyling.defaultsKey) private var messageStyling = true

    var body: some View {
        Form {
            SharedSection {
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
                accentRow
            }

            textSizeSection

            SharedSection {
                settingsToggleRow(
                    icon: "character.cursor.ibeam",
                    title: String(localized: .preferencesInterfaceAutofocusHeader),
                    isOn: autofocusBinding
                )
            } footer: {
                Text(.preferencesInterfaceAutofocusFooter)
            }

            SharedSection {
                settingsToggleRow(
                    icon: "textformat",
                    title: String(localized: .preferencesInterfaceMessageStylingHeader),
                    isOn: Binding(
                        get: { messageStyling },
                        set: { on in Task { await env.setMessageStyling(on) } }
                    )
                )
                .accessibilityIdentifier("settings.messageStyling")
            }

            #if targetEnvironment(macCatalyst)
            SharedSection {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "menubar.rectangle") },
                    title: String(localized: "Settings.General.menuBarIcon", defaultValue: "Show icon in the menu bar"),
                    trailingItem: {
                        Toggle("", isOn: Binding(get: { env.showsMenuBarIcon }, set: { env.setMenuBarIconShown($0) }))
                            .labelsHidden()
                            .tint(SharedStyle.Colors.Elements.active)
                    }
                )
            }
            #endif
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: SettingsTitle.appearance,
            subtitle: nil,
            leading: {
                PageBackButton()
            }
        )
    }
}

private extension InterfaceSettingsScreen {
    /// The text size: a few steps on a slider between a small and a big
    /// letter, its value, and a message drawn at it as the chat draws one,
    /// every screen following as it moves (Telegram for macOS's "Font
    /// size", kept to steps).
    var textSizeSection: some View {
        SharedSection {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "textformat.size")
                },
                title: String(localized: .preferencesInterfaceTextSizeHeader),
                trailingItem: {
                    Text(textSizeValue)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .monospacedDigit()
                }
            )

            HStack(spacing: SharedStyle.Space.x12) {
                Image(systemName: "textformat.size.smaller")
                    .font(SharedStyle.Fonts.caption)
                    .accessibilityHidden(true)
                Slider(
                    value: textSizeIndexBinding,
                    in: 0 ... Double(TextScale.steps.count - 1),
                    step: 1
                ) {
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

            textSizePreview
        } footer: {
            Text(.preferencesInterfaceTextSizeFooter)
        }
    }

    /// A message in our own bubble, at the size picked and in the accent picked.
    var textSizePreview: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text(.preferencesInterfaceTextSizePreview)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Chat.outboundAttr)
            Text(Date.now, style: .time)
                .font(SharedStyle.Fonts.caption2)
                .foregroundStyle(SharedStyle.Colors.Chat.outboundAttr.opacity(0.7))
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x8)
        .background(
            SharedStyle.Colors.Chat.outboundStartGradient,
            in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous)
        )
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, SharedStyle.Space.x4)
        .listRowBackground(SharedStyle.Colors.ChatBackground.base)
        .accessibilityElement(children: .combine)
    }

    /// "Default", else the step as a share of it ("120 %").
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

    /// the presets as swatches in their tone for this theme; the one in force ringed
    var accentRow: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(spacing: SharedStyle.Space.x12) {
                SharedSettingsItemSystemIcon(iconName: "paintbrush")
                Text(String(localized: "Settings.accent", defaultValue: "Accent"))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            HStack(spacing: 0) {
                ForEach(AppAccent.allCases) { preset in
                    Button {
                        accent = preset
                    } label: {
                        Circle()
                            .fill(SharedStyle.Colors.Elements.active)
                            .environment(\.appAccent, preset)
                            .frame(width: 22, height: 22)
                            .padding(3)
                            .overlay {
                                Circle().strokeBorder(preset == accent ? SharedStyle.Colors.Text.main : .clear, lineWidth: 2)
                            }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(preset.title)
                    .accessibilityAddTraits(preset == accent ? .isSelected : [])
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}
