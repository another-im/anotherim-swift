import PhotosUI
import SwiftUI
import UIKit

/// After a broker sign-in: this is you (porting guide D6, `ProfileSetupSheet.qml`).
/// A picture (the broker's, or one picked here), the name the sign-in
/// stated, and whether to be listed in the directory. Nothing is published
/// before Save; Save is `vcard set_name` (or `vcard clear_name`), `nick publish`
/// and `avatar publish`, all requests, and the sheet closes once every one
/// has answered. Offered once per account: `profile_answered`.
struct ProfileSetupSheet: View {
    @StateObject private var model: ProfileSetupModel
    @Environment(\.dismiss) private var dismiss
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsPicker = false
    @FocusState private var nameFocused: Bool

    init(env: AppEnvironment, account: BareJID, profile: SsoProfile) {
        _model = StateObject(wrappedValue: ProfileSetupModel(env: env, account: account, profile: profile))
    }

    /// Whether the sheet is due for this account: not answered before.
    static func isDue(env: AppEnvironment, account: BareJID) async -> Bool {
        guard let api = try? env.api() else { return false }
        let answered = (try? await api.settingGet(ProfileSetupModel.answeredKey, acc: account.rawValue)) ?? ""
        return answered.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: SharedStyle.Spacing.default) {
                    photoControl

                    HStack(spacing: SharedStyle.Spacing.default) {
                        Button {
                            showsPicker = true
                        } label: {
                            Text(model.photo == nil
                                ? String(localized: "ProfileSetup.photo.choose", defaultValue: "Choose a picture")
                                : String(localized: "ProfileSetup.photo.change", defaultValue: "Change picture"))
                        }
                        .buttonStyle(MicroButtonStyle())
                        .disabled(model.busy)

                        if model.photo != nil {
                            Button {
                                model.dropPhoto()
                            } label: {
                                Text(String(localized: "ProfileSetup.photo.none", defaultValue: "No picture"))
                            }
                            .buttonStyle(MicroButtonStyle())
                            .disabled(model.busy)
                        }
                    }

                    if model.photoOrigin == .broker {
                        Text(String(
                            localized: "ProfileSetup.photo.broker",
                            defaultValue: "Your picture, as the sign-in service provided it."
                        ))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                    }
                }

                VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                    SharedInputView(header: String(localized: "ProfileSetup.name", defaultValue: "Name")) {
                        TextField("", text: $model.displayName)
                            .focused($nameFocused)
                            .font(SharedStyle.Fonts.callout)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .textContentType(.name)
                            .submitLabel(.done)
                            .onSubmit {
                                nameFocused = false
                            }
                            .padding(SharedStyle.Padding.medium)
                            .background {
                                RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                                    .fill(SharedStyle.Colors.Shape.white)
                                    .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
                            }
                    }
                    Text(String(
                        localized: "ProfileSetup.name.hint",
                        defaultValue: "As the sign-in stated it. Your contacts see this name."
                    ))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

                VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                    Toggle(isOn: $model.listed) {
                        Text(String(localized: "ProfileSetup.listed", defaultValue: "List me in the directory"))
                            .font(SharedStyle.Fonts.callout.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                    .tint(SharedStyle.Colors.Elements.active)
                    .disabled(model.busy)
                    Text(String(
                        localized: "ProfileSetup.listed.hint",
                        defaultValue: "Listed, anyone on this service can find you by name and see your picture. Unlisted, only people you accept can, and others need an invitation from you."
                    ))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize(horizontal: false, vertical: true)
                }

                if let error = model.error {
                    Text(error)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: SharedStyle.Spacing.default) {
                    Button {
                        nameFocused = false
                        model.save()
                    } label: {
                        if model.busy {
                            ProgressView()
                                .tint(SharedStyle.Colors.Text.primaryButton)
                        } else {
                            Text(.globalSave)
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.busy)

                    Button {
                        dismiss()
                    } label: {
                        Text(String(localized: "ProfileSetup.later", defaultValue: "Later"))
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.busy)
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.top, SharedStyle.Padding.default)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .sharedTopBar(
            title: String(localized: "ProfileSetup.title", defaultValue: "This is you"),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    isEnabled: !model.busy,
                    action: {
                        dismiss()
                    }
                )
            }
        )
        .sharedTopBarOverWindow()
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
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

    private var photoControl: some View {
        Button {
            showsPicker = true
        } label: {
            ZStack {
                Circle()
                    .fill(SharedStyle.Colors.Shape.white)
                    .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
                if let photo = model.photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(SharedStyle.Colors.Text.placeholder)
                }
            }
            .frame(width: 112, height: 112)
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
    }
}

// MARK: - The model

/// `state/profile-setup.ts` and `backend/ProfileSetup.cpp`: what is shown,
/// what Save sends, and the once-per-account marker.
@MainActor
final class ProfileSetupModel: ObservableObject {
    static let answeredKey = "profile_answered"
    static let avatarEdge = 128

    enum PhotoOrigin: Equatable {
        case none
        case broker
        case picked
    }

    @Published var displayName: String
    @Published var listed = false
    @Published private(set) var photo: UIImage?
    @Published private(set) var photoOrigin: PhotoOrigin = .none
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var done = false

    let account: BareJID
    private let env: AppEnvironment
    private let givenName: String
    private let familyName: String
    /// Bumped by begin and save, so a slow answer about an older run is dropped.
    private var run: UInt64 = 0

    init(env: AppEnvironment, account: BareJID, profile: SsoProfile) {
        self.env = env
        self.account = account
        givenName = profile.givenName
        familyName = profile.familyName
        displayName = profile.suggestedName
        if let brokerPhoto = profile.photo, let image = AvatarService.sourceImage(brokerPhoto.data) {
            photo = image
            photoOrigin = .broker
        }
    }

    /// What the vCard says today prefills "listed": a published FN means
    /// listed, else the switch starts off.
    func begin() async {
        run &+= 1
        let thisRun = run
        guard let api = try? env.api() else { return }
        if let vcard = try? await api.vcardOwn(account.rawValue), run == thisRun, vcard.fetched {
            listed = !vcard.fullName.isEmpty
        }
    }

    func pick(_ item: PhotosPickerItem) async {
        error = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = AvatarService.sourceImage(data) else {
                throw SsoError(String(localized: "ProfileSetup.error.unreadable", defaultValue: "Could not read that picture."))
            }
            photo = image
            photoOrigin = .picked
        } catch {
            self.error = error.localizedDescription
        }
    }

    func dropPhoto() {
        photo = nil
        photoOrigin = .none
    }

    /// Publish: the vCard name (or clear it), the PEP nick, the picture --
    /// all requests, and the screen is done when every one has answered
    /// without an error; then the answer is recorded.
    func save() {
        guard !busy else { return }
        guard let api = try? env.api() else {
            error = XMPPError.notRunning.message
            return
        }
        error = nil
        busy = true
        run &+= 1
        let thisRun = run
        let acc = account.rawValue
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = listed
        let given = givenName
        let family = familyName
        let encoded: ProfileAvatarEncoder.Encoded?
        if let photo {
            do {
                encoded = try ProfileAvatarEncoder.encodePNG(photo, edge: Self.avatarEdge)
            } catch {
                busy = false
                self.error = error.localizedDescription
                return
            }
        } else {
            encoded = nil
        }

        Task { [weak self] in
            var failures: [String] = []
            await withTaskGroup(of: String?.self) { group in
                // The directory lists what the vCard says: a name there when
                // listed, none when not. The photo is the avatar publish below.
                group.addTask {
                    do {
                        if listed, !name.isEmpty {
                            try await api.vcardSetName(acc, fullName: name, given: given, family: family, nickname: name)
                        } else {
                            try await api.vcardClearName(acc)
                        }
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }
                // Contacts see a name either way: the PEP nick is theirs to
                // read, not the directory's to index.
                if !name.isEmpty {
                    group.addTask {
                        do {
                            try await api.nickPublish(acc, nick: name)
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
                if let encoded {
                    group.addTask {
                        do {
                            try await api.avatarPublish(acc, data: encoded.data, type: "image/png", width: encoded.width, height: encoded.height)
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
                for await failure in group {
                    if let failure {
                        failures.append(failure)
                    }
                }
            }
            guard let self, self.run == thisRun else { return }
            self.busy = false
            if let first = failures.first {
                self.error = first.isEmpty ? String(localized: "ProfileSetup.error.save", defaultValue: "Could not save.") : first
                return
            }
            // Answered: the next sign-in does not ask again.
            await api.settingSet(Self.answeredKey, value: "1", acc: acc)
            self.done = true
        }
    }
}

// MARK: - The picture

/// A picture as the avatar publish wants it: centre-cropped square, scaled
/// to `edge` (128, as the Qt client's `QImageAvatarEncoder` and the JS
/// `encodeAvatar`), PNG.
enum ProfileAvatarEncoder {
    struct Encoded: Sendable {
        let data: Data
        let width: Int
        let height: Int
    }

    @MainActor
    static func encodePNG(_ image: UIImage, edge: Int) throws -> Encoded {
        let size = image.size
        guard size.width > 0, size.height > 0, edge > 0 else {
            throw SsoError(String(localized: "ProfileSetup.error.unreadable", defaultValue: "Could not read that picture."))
        }
        let target = CGFloat(edge)
        let side = min(size.width, size.height)
        let scale = target / side
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        let origin = CGPoint(x: (target - drawn.width) / 2, y: (target - drawn.height) / 2)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target), format: format)
        let data = renderer.pngData { _ in
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
        guard !data.isEmpty else {
            throw SsoError(String(localized: "ProfileSetup.error.encode", defaultValue: "Could not encode the picture."))
        }
        return Encoded(data: data, width: edge, height: edge)
    }
}
