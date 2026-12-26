import SwiftUI
import UIKit

/// a contact's or a room member's keys by QR code, as Conversations does (anotherim-js verify-keys.ts): this device's
/// key as a code for them to scan, and theirs read off the camera, or pasted where there is none. a code that names
/// the key of one of their devices sets it Verified; nothing else is touched
struct VerifyContact: View {
    private enum Way {
        case code
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: OMEMODevicesModel
    let name: String
    @State private var result: OMEMOCodeResult?
    @State private var busy = false
    @State private var pasted = ""
    @State private var scans = false

    init(model: OMEMODevicesModel, name: String, result: OMEMOCodeResult? = nil) {
        self.model = model
        self.name = name
        _result = State(initialValue: result)
    }

    var body: some View {
        NavigationStack {
            VerifyFrame(
                head: VerifyHead(name: name, detail: model.peer.rawValue, why: SecretWords.whoIsThere(name)),
                way: .constant(Way.code),
                outcome: result?.outcome,
                isWorking: busy,
                actions: actions,
                onClose: { dismiss() },
                content: { ownCode }
            )
            .navigationDestination(isPresented: $scans) {
                VerifyScanPage { code in
                    scans = false
                    read(code)
                }
            }
        }
    }

    @ViewBuilder private var ownCode: some View {
        KitSection(
            title: String(localized: "Omemo.verify.show", defaultValue: "Show this to them"),
            note: String(localized: "Omemo.verify.showNote", defaultValue: "Scanning it on their device marks this device trusted there")
        ) {
            if model.ownDeviceID != 0, !model.ownFingerprint.isEmpty {
                VerifyCodeImage(
                    uri: OMEMOKeyCode.uri(jid: model.owner.rawValue, device: model.ownDeviceID, fingerprint: model.ownFingerprint),
                    label: String(localized: "Omemo.verify.show", defaultValue: "Show this to them")
                )
            } else {
                Text(String(localized: "Omemo.devices.ownPending", defaultValue: "Gets its key once the account connects"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        KitSection {
            VerifyPasteRow(text: $pasted, isWorking: busy) { read(pasted) }
        }
    }

    private var actions: [VerifyAction] {
        switch result {
        case .verified:
            []

        case .someoneElse, .noMatch, .keyChanged:
            [VerifyAction(title: String(localized: "OwnVerify.again", defaultValue: "Try again")) { result = nil }]

        case nil:
            [VerifyAction(title: String(localized: "Omemo.verify.scan", defaultValue: "Scan theirs"), systemImage: "qrcode.viewfinder") { scans = true }]
        }
    }

    private func read(_ code: String) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await model.verify(code: code)
            busy = false
            pasted = ""
            self.result = result
            if case .verified = result { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }
}

extension OMEMOCodeResult {
    var outcome: VerifyOutcome {
        switch self {
        case .someoneElse:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.someoneElse", defaultValue: "That code belongs to someone else"))

        case .noMatch:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.noMatch", defaultValue: "No key of theirs matches that code"))

        case .keyChanged:
            VerifyOutcome(kind: .failed, title: OMEMOChatWords.keyChanged)

        case .verified(let count):
            VerifyOutcome(kind: .verified, title: count == 1
                ? String(localized: "Omemo.verify.oneDone", defaultValue: "1 key verified")
                : String(localized: "Omemo.verify.done", defaultValue: "\(count) keys verified."))
        }
    }
}
