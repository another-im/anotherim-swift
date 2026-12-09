import SwiftfulRouting
import SwiftUI

/// A contact's OMEMO keys: the state card saying how the next message goes out and why, their keys with the QR
/// check beside the heading and each key's trust, and our own devices that wait for a decision. Read through
/// the pair's shared `OMEMODevicesModel`, attached while on screen; closing changes nothing.
struct OMEMOKeysPage: View {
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
            keysSection
            ownSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tint(SharedStyle.Colors.Elements.active)
        .kitPageBar(String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"), subtitle: model.peer.rawValue)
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
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button(String(localized: .globalOk), role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var stateSection: some View {
        Section {
            let state = model.chatState
            let isOff = state?.enabled == false
            KitRow(
                title: OMEMOChatWords.title(state),
                subtitle: OMEMOChatWords.reason(state, name: name),
                leading: {
                    KitIconTile(
                        systemImage: isOff ? "lock.open.fill" : "lock.fill",
                        tint: isOff ? SharedStyle.Colors.Status.orange : SharedStyle.Colors.Status.green
                    )
                },
                trailing: { EmptyView() }
            )
        }
    }

    private var keysSection: some View {
        Section {
            OMEMOKeyRows(model: model) { message in
                router.showStatusToast(.warning(title: message))
            }
        } header: {
            let who = name
            OMEMOKeysHeader(title: String(localized: "Omemo.keys.theirs", defaultValue: "\(who)'s keys"), onVerify: showVerify)
        } footer: {
            Text(String(localized: "Omemo.keys.hint", defaultValue: "Compare keys before marking one verified. Tap a key to copy"))
                .font(SharedStyle.Fonts.sectionNote)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    /// our own devices nobody has decided about yet; none, no section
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

    /// the qr check, the next page of the keys' modal
    private func showVerify() {
        router.showModal(in: modal) { [model] in
            OMEMOVerifyKeysPage(model: model)
        }
    }
}
