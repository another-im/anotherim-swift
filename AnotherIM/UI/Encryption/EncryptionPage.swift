import SwiftfulRouting
import SwiftUI

/// Whose OMEMO keys a page shows: a contact's devices, or every member's of a group.
enum EncryptionPageSubject {
    case contact(owner: BareJID, peer: BareJID)
    case room(RoomViewModel)
}

/// The keys page for `subject`, wherever it is opened.
struct EncryptionPage: View {
    let subject: EncryptionPageSubject
    let env: AppEnvironment

    var body: some View {
        switch subject {
        case let .contact(owner, peer):
            OMEMOKeysScreen(env: env, owner: owner, peer: peer)

        case let .room(room):
            RoomEncryptionScreen(room: room)
        }
    }
}

/// How the keys open from where they were asked for (web's `openEncryptionInfo`): always a modal of their own,
/// never a page pushed with Back.
enum EncryptionRoute: Equatable {
    /// a new modal over the window, or over the modal the opener is in: the wide window, where the contact's page stays
    /// in the info panel underneath
    case overWindow
    /// the opener's modal closed first, then the keys' opened in its place: a phone's sheets (the user, 2026-11-12)
    case replacingModal

    static func from(inModal: Bool, isWideWindow: Bool) -> EncryptionRoute {
        inModal && !isWideWindow ? .replacingModal : .overWindow
    }
}

extension AnyRouter {
    /// The OMEMO keys, the one way to them (a contact's Encryption, a group's, the chat header's padlock, the security
    /// strip, a group's banner), a modal of their own as `EncryptionRoute` says.
    @MainActor
    func showEncryption(_ subject: EncryptionPageSubject, env: AppEnvironment, from modal: SharedModal?, isWideWindow: Bool) {
        let keys = { EncryptionPage(subject: subject, env: env) }
        switch EncryptionRoute.from(inModal: modal != nil, isWideWindow: isWideWindow) {
        case .overWindow:
            showModal(size: .keys, keys)

        case .replacingModal:
            leaveModal(modal) { router in
                router.showModal(size: .keys, keys)
            }
        }
    }
}

extension SharedModalSize {
    /// the keys over a contact's page: a little wider than the page, so it reads as over it
    static let keys = SharedModalSize(width: 520, height: 680)
}

/// A contact's OMEMO keys (web's encryption-info.ts) on the kit: how the next message goes out and why
/// (`omemo chat_state`); "<name>'s keys" with the QR check in its heading, each key with its trust and the note under
/// them; our own devices still waiting for a decision. The switch is the padlock's long press, the versions the
/// contact card's Only devices with modern encryption. Read through the pair's shared model while on screen.
struct OMEMOKeysScreen: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @StateObject private var model: OMEMODevicesModel
    @StateObject private var own: OMEMODevicesModel
    @State private var name: String
    private let env: AppEnvironment

    init(env: AppEnvironment, owner: BareJID, peer: BareJID) {
        self.env = env
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: peer))
        _own = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: owner))
        _name = State(initialValue: peer.localpart ?? peer.rawValue)
    }

    var body: some View {
        KitForm {
            Section {
                let state = model.chatState
                OMEMOStateRow(isOn: state?.enabled != false, title: OMEMOChatWords.title(state), reason: OMEMOChatWords.reason(state, name: name))
            }
            Section {
                OMEMOTrustList(model: model) { message in
                    router.showStatusToast(.warning(title: message))
                }
            } header: {
                OMEMOKeysHeader(title: String(localized: "Omemo.keys.theirs", defaultValue: "\(name)'s keys"), onVerify: showVerify)
            } footer: {
                KitSectionNote(text: String(localized: "Omemo.keys.hint", defaultValue: "Compare keys before marking one verified. Tap a key to copy"))
            }
            ownSection
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"), subtitle: model.peer.rawValue)
        .task {
            await readName()
            await model.attach()
        }
        .task { await own.attach() }
        .onDisappear {
            model.detach()
            own.detach()
        }
        .alert(String(localized: .globalError), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    /// our own devices nobody has decided about yet (web's `#ownSection`); none, no section
    @ViewBuilder private var ownSection: some View {
        let waiting = own.devices.filter { $0.active && $0.trust == .undecided }
        if !waiting.isEmpty {
            KitSection(title: String(localized: "Omemo.keys.yourDevices", defaultValue: "Your devices")) {
                ForEach(waiting) { device in
                    OMEMOKeyRow(
                        device: device,
                        onPick: { level in Task { await own.setLevel(device.id, level) } },
                        onAccept: { _ in }
                    )
                }
            }
        }
    }

    /// their name as the roster has it, for the heading and the state's words
    private func readName() async {
        guard let rows = try? await env.api().rosterGet(model.owner.rawValue) else { return }
        let named = rows.first { $0.jid.lowercased() == model.peer.rawValue }?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !named.isEmpty { name = named }
    }

    /// the QR check, the next page of the keys' modal
    private func showVerify() {
        router.showModal(in: modal) { [model] in
            OMEMOVerifyKeysScreen(model: model)
        }
    }
}

/// A keys section's heading: whose keys, and the QR check at its trailing edge.
struct OMEMOKeysHeader: View {
    let title: String
    let onVerify: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            KitSectionTitle(text: title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Button(action: onVerify) {
                Image(systemName: "qrcode.viewfinder")
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Omemo.keys.verifyQR", defaultValue: "Verify keys with a QR code"))
            .accessibilityIdentifier("omemo.keys.verify")
        }
    }
}
