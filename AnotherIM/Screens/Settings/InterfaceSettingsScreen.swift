import SwiftfulRouting
import SwiftUI

struct InterfaceSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage("AppAppearance") private var appearance: AppAppearance = .system
    /// XEP-0393 styling drawn in the bubbles (`MessageStyling`), on by default.
    @AppStorage(MessageStyling.defaultsKey) private var messageStyling = true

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

            textSizeSection

            Section {
                settingsToggleRow(
                    icon: "character.cursor.ibeam",
                    title: String(localized: .preferencesInterfaceAutofocusHeader),
                    isOn: autofocusBinding
                )
            } footer: {
                Text(.preferencesInterfaceAutofocusFooter)
            }

            Section {
                settingsToggleRow(
                    icon: "textformat",
                    title: String(localized: .preferencesInterfaceMessageStylingHeader),
                    isOn: $messageStyling
                )
                .accessibilityIdentifier("settings.messageStyling")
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
    /// The text size: a few steps on a slider between a small and a big
    /// letter, its value, and a message drawn at it as the chat draws one,
    /// every screen following as it moves (Telegram for macOS's "Font
    /// size", kept to steps).
    var textSizeSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "textformat.size")
                },
                title: String(localized: .preferencesInterfaceTextSizeHeader),
                trailingItem: {
                    Text(textSizeValue)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .monospacedDigit()
                }
            )

            HStack(spacing: SharedStyle.Spacing.default) {
                Image(systemName: "textformat.size.smaller")
                    .font(SharedStyle.Fonts.body4)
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
                    .font(SharedStyle.Fonts.head2)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(SharedStyle.Colors.Text.sub)

            textSizePreview
        } footer: {
            Text(.preferencesInterfaceTextSizeFooter)
        }
    }

    /// A message in an incoming bubble, at the size picked.
    var textSizePreview: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            Text(.preferencesInterfaceTextSizePreview)
                .font(SharedStyle.Fonts.body1)
                .foregroundStyle(SharedStyle.Colors.Text.main)
            Text(Date.now, style: .time)
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .padding(.horizontal, SharedStyle.Padding.medium)
        .padding(.vertical, SharedStyle.Padding.small)
        .background(
            SharedStyle.Colors.Chat.inbound,
            in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SharedStyle.Spacing.small)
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
}
