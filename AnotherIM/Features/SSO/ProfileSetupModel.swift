import PhotosUI
import SwiftUI
import UIKit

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
        format.preferredRange = .standard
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
