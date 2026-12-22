import PhotosUI
import SwiftUI

/// After a broker sign-in, "This is you": the picture (the broker's, or one picked), the name the sign-in stated,
/// and whether to be listed in the directory. Nothing goes out before Save (`ProfileSetupModel`); Later closes it.
/// Offered once per account.
struct ProfileSetupSheet: View {
    @StateObject private var model: ProfileSetupModel
    @Environment(\.dismiss) private var dismiss
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsPicker = false
    @FocusState private var nameFocused: Bool

    init(env: AppEnvironment, account: BareJID, profile: SsoProfile) {
        _model = StateObject(wrappedValue: ProfileSetupModel(env: env, account: account, profile: profile))
    }

    /// whether the sheet is due for this account: not answered before
    static func isDue(env: AppEnvironment, account: BareJID) async -> Bool {
        guard let api = try? env.api() else { return false }
        let answered = (try? await api.settingGet(ProfileSetupModel.answeredKey, acc: account.rawValue)) ?? ""
        return answered.isEmpty
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: "ProfileSetup.title", defaultValue: "This is you"),
            confirmTitle: String(localized: .globalSave),
            canConfirm: !model.busy,
            canCancel: !model.busy,
            isWorking: model.busy,
            error: model.error,
            onCancel: { dismiss() },
            onConfirm: {
                nameFocused = false
                model.save()
            },
            content: { form }
        )
        .interactiveDismissDisabled(model.busy)
        .photosPicker(isPresented: $showsPicker, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task {
                await model.pick(item)
                pickedItem = nil
            }
        }
        .task {
            await model.begin()
        }
        .onChange(of: model.done) { _, done in
            if done {
                dismiss()
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        Section {
            photoHead
        }

        KitSection(
            title: String(localized: "ProfileSetup.name", defaultValue: "Name"),
            note: String(localized: "ProfileSetup.name.hint", defaultValue: "As the sign-in stated it. Your contacts see this name.")
        ) {
            TextField(String(localized: "ProfileSetup.name", defaultValue: "Name"), text: $model.displayName)
                .font(SharedStyle.Fonts.body)
                .focused($nameFocused)
                .textContentType(.name)
                .submitLabel(.done)
                .onSubmit { nameFocused = false }
        }

        KitSection(note: String(
            localized: "ProfileSetup.listed.hint",
            defaultValue: "Listed, anyone on this service can find you by name and see your picture. Unlisted, only people you accept can, and others need an invitation from you."
        )) {
            KitToggleRow(title: String(localized: "ProfileSetup.listed", defaultValue: "List me in the directory"), isOn: $model.listed)
                .disabled(model.busy)
        }

        Section {
            Button(String(localized: "ProfileSetup.later", defaultValue: "Later")) {
                dismiss()
            }
            .buttonStyle(.kitSecondary)
            .disabled(model.busy)
            .signInButtonRow()
        }
    }

    private var photoHead: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Button {
                showsPicker = true
            } label: {
                let side = SharedStyle.Fonts.element(SharedListRowIconSize.large.size)
                Group {
                    if let photo = model.photo {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle")
                            .font(SharedStyle.Fonts.shapeGlyph(side * 0.5, weight: .light))
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(.tertiarySystemFill))
                    }
                }
                .frame(width: side, height: side)
                .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .accessibilityLabel(String(localized: "ProfileSetup.photo.choose", defaultValue: "Choose a picture"))

            HStack(spacing: SharedStyle.Space.x16) {
                Button(model.photo == nil
                    ? String(localized: "ProfileSetup.photo.choose", defaultValue: "Choose a picture")
                    : String(localized: "ProfileSetup.photo.change", defaultValue: "Change picture")) {
                    showsPicker = true
                }
                if model.photo != nil {
                    Button(String(localized: "ProfileSetup.photo.none", defaultValue: "No picture"), role: .destructive) {
                        model.dropPhoto()
                    }
                }
            }
            .buttonStyle(.borderless)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .disabled(model.busy)

            if model.photoOrigin == .broker {
                Text(String(localized: "ProfileSetup.photo.broker", defaultValue: "Your picture, as the sign-in service provided it."))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }
}
