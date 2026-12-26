import SwiftfulRouting
import SwiftUI

/// Whose OMEMO keys a page shows: a contact's devices, or every member's
/// of a group.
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

/// How the keys open from where they were asked for (encryption-info.ts
/// `openEncryptionInfo`): always a modal of their own, never a page pushed
/// with Back.
enum EncryptionRoute: Equatable {
    /// A new modal over the window, or over the modal the opener is in:
    /// the wide window, where the contact's page stays in the info panel
    /// (or its dialog) underneath, as anotherim-js has it.
    case overWindow
    /// The opener's modal closed first, then the keys' opened in its
    /// place: a phone's sheets (the user, 2026-11-12: "a NEW modal that
    /// REPLACES the contact info modal").
    case replacingModal

    static func from(inModal: Bool, isWideWindow: Bool) -> EncryptionRoute {
        inModal && !isWideWindow ? .replacingModal : .overWindow
    }
}

extension AnyRouter {
    /// The OMEMO keys, the one way to them -- the contact's Encryption
    /// tile, a group's, the chat header's padlock, the security strip, a
    /// room's banner -- a modal of their own as `EncryptionRoute` says. A
    /// modal from a page in the wide window's info panel is the window's
    /// like any other: it sits over the panel, and closing it leaves the
    /// panel as it was.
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
    /// The OMEMO keys over a contact's page: a little wider than the page, so it reads as over it.
    static let keys = SharedModalSize(width: 520, height: 680)
}

/// A contact's OMEMO keys (anotherim-js encryption-info.ts, the "OMEMO
/// keys" window): the state card, saying how the next message goes out and
/// why (`omemo chat_state`); "Only devices with modern encryption" while the
/// chat is encrypted (views/modern-only.ts); "<name>'s keys" with the QR
/// check beside it, the hint, and each key with its trust
/// (`SharedOMEMOTrustList`); and our own devices that wait for a decision.
/// Encryption's own on/off switch is not here: it is the padlock's long press.
///
/// Read through the pair's shared `OMEMODevicesModel`, attached while on
/// screen; closing changes nothing.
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
        List {
            stateSection
            modernOnlySection
            keysSection
            ownSection
        }
        .listSectionSpacing(.compact)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"), subtitle: model.peer.rawValue)
        .task {
            await readName()
            await model.attach()
        }
        .task { await own.attach() }
        .onDisappear {
            model.detach()
            own.detach()
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var stateSection: some View {
        SharedSection {
            let state = model.chatState
            HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
                let isPending = state?.isPending == true
                let isOff = state?.enabled == false
                Image(systemName: isPending ? "clock" : isOff ? "lock.open.fill" : "lock.fill")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(isPending ? SharedStyle.Colors.Text.sub : isOff ? SharedStyle.Colors.Status.orange : SharedStyle.Colors.Status.green)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(OMEMOChatWords.title(state))
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    let reason = OMEMOChatWords.reason(state, name: name)
                    if !reason.isEmpty {
                        Text(reason)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            .padding(.vertical, SharedStyle.Space.x8)
            .accessibilityElement(children: .combine)
        }
    }

    /// The chat's OMEMO mode as one switch: on `modern`, off `auto`; greyed offline or while the mode is read; a
    /// refusal is said and the switch goes back.
    @ViewBuilder private var modernOnlySection: some View {
        if model.chatState?.enabled == true {
            SharedSection {
                KitToggleRow(
                    title: String(localized: "Omemo.modernOnly.title", defaultValue: "Only devices with modern encryption"),
                    subtitle: String(localized: "Omemo.modernOnly.subtitle", defaultValue: "Older apps won’t read your messages"),
                    systemImage: "lock.shield",
                    tint: Color(.systemGreen),
                    isOn: Binding(get: { model.mode == .modern }, set: { on in Task { await setModernOnly(on) } })
                )
                .disabled(!model.connection.permitsOnlineActions || model.mode == nil)
                .accessibilityIdentifier("omemo.keys.modernOnly")
            }
        }
    }

    private var keysSection: some View {
        SharedSection {
            SharedOMEMOTrustList(model: model) { message in
                router.showStatusToast(.warning(title: message))
            }
        } header: {
            HStack {
                Text(String(localized: "Omemo.keys.theirs", defaultValue: "\(name)'s keys"))
                Spacer()
                Button(action: showVerify) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(SharedStyle.Fonts.glyph)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Omemo.keys.verifyQR", defaultValue: "Verify keys with a QR code"))
                .accessibilityIdentifier("omemo.keys.verify")
            }
        } footer: {
            Text(String(
                localized: "Omemo.keys.hint",
                defaultValue: "Compare keys before marking one verified. Tap a key to copy"
            ))
        }
    }

    /// Our own devices nobody has decided about yet (encryption-info.ts `#ownSection`); none, no section.
    @ViewBuilder private var ownSection: some View {
        let waiting = own.devices.filter { $0.active && $0.trust == .undecided }
        if !waiting.isEmpty {
            SharedSection(String(localized: "Omemo.keys.yourDevices", defaultValue: "Your devices")) {
                ForEach(waiting) { device in
                    SharedOMEMOKeyRow(
                        device: device,
                        onPick: { level in
                            Task {
                                if await !own.setLevel(device, level) { router.showStatusToast(.warning(title: OMEMOChatWords.keyChanged)) }
                            }
                        },
                        onAccept: { _ in }
                    )
                }
            }
        }
    }

    /// Their name as the roster has it, for the heading and the state's words.
    private func readName() async {
        guard let rows = try? await env.api().rosterGet(model.owner.rawValue) else { return }
        let named = rows.first { $0.jid.lowercased() == model.peer.rawValue }?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !named.isEmpty { name = named }
    }

    private func setModernOnly(_ on: Bool) async {
        do {
            try await model.setModernOnly(on)
        } catch {
            let reason = XMPPError.from(error).message
            router.showStatusToast(.warning(title: String(localized: "Omemo.modernOnly.failed", defaultValue: "Could not change the encryption: \(reason)")))
        }
    }

    /// The QR check (verify-keys.ts), the next page of the keys' modal.
    private func showVerify() {
        router.showModal(in: modal) { [model] in
            OMEMOVerifyKeysScreen(model: model)
        }
    }
}
