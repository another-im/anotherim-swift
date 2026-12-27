import Combine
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
    @ObservedObject private var model: OMEMODevicesModel
    @ObservedObject private var reader: VerifyCodeReader
    private let name: String
    @State private var scans = false

    init(reader: VerifyCodeReader, name: String) {
        model = reader.model
        self.reader = reader
        self.name = name
    }

    var body: some View {
        NavigationStack {
            VerifyFrame(
                head: VerifyHead(
                    name: name,
                    detail: model.peer.rawValue,
                    line: ownCode == nil ? nil : String(localized: "Omemo.verify.show", defaultValue: "Show this to them")
                ),
                way: .constant(Way.code),
                outcome: reader.result?.outcome,
                isWorking: reader.isBusy,
                isWhole: !reader.paste.isOpen,
                actions: actions,
                onClose: { dismiss() },
                content: { content }
            )
            .navigationDestination(isPresented: $scans) {
                VerifyScanPage { code in
                    scans = false
                    read(code)
                }
            }
        }
    }

    private var ownCode: UIImage? {
        guard model.ownDeviceID != 0, !model.ownFingerprint.isEmpty else { return nil }
        return VerifyCodeImage.image(OMEMOKeyCode.uri(jid: model.owner.rawValue, device: model.ownDeviceID, fingerprint: model.ownFingerprint))
    }

    @ViewBuilder private var content: some View {
        KitSection(note: ownCode == nil ? nil : String(localized: "Omemo.verify.showNote", defaultValue: "Once they scan it, they trust this device")) {
            if let ownCode {
                VerifyCodeImage(image: ownCode)
            } else {
                Text(String(localized: "Omemo.devices.ownPending", defaultValue: "Gets its key once the account connects"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        if reader.paste.isOpen {
            KitSection {
                VerifyPasteRow(paste: $reader.paste, isWorking: reader.isBusy, usesOnReturn: true) { read(reader.paste.text) }
            }
        }
    }

    var actions: [VerifyAction] {
        switch reader.result {
        case .verified:
            []

        case .unreadable, .someoneElse, .noMatch, .keyChanged, .partly, .failed:
            [VerifyAction(title: String(localized: "OwnVerify.again", defaultValue: "Try again")) { reader.close() }]

        case nil:
            [VerifyAction(title: String(localized: "Omemo.verify.scan", defaultValue: "Scan theirs"), systemImage: "qrcode.viewfinder") { scans = true }]
                + VerifyPasteRow.opening($reader.paste)
        }
    }

    private func read(_ code: String) {
        Task {
            guard let result = await reader.read(code) else { return }
            reader.paste = VerifyPaste()
            if case .verified = result { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }
}

/// what is pasted, and what the last code did, until it is closed or one of the keys it was read against changes. held by the page that opens
/// the sheet: swiftui builds the sheet's content anew when a tap puts the keyboard away
@MainActor
final class VerifyCodeReader: ObservableObject, Identifiable {
    @Published private(set) var result: OMEMOCodeResult?
    @Published private(set) var isBusy = false
    @Published var paste: VerifyPaste
    let model: OMEMODevicesModel
    private var keys: [OMEMODevice] = []
    private var watch: AnyCancellable?

    init(model: OMEMODevicesModel, result: OMEMOCodeResult? = nil, paste: VerifyPaste = VerifyPaste()) {
        self.model = model
        self.result = result
        self.paste = paste
        keys = model.devices
        watch = model.$devices.sink { [weak self] devices in
            guard let self, self.result != nil, Self.isChanged(keys, devices) else { return }
            self.result = nil
        }
    }

    /// nil while another code is read
    func read(_ code: String) async -> OMEMOCodeResult? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        let before = model.devices
        let read = await model.verify(code: code)
        keys = model.devices
        // the key verified may be gone by the time libtacky answers
        if case .verified = read, Self.isChanged(before, keys) {
            result = .keyChanged
        } else {
            result = read
        }
        return result
    }

    func close() {
        result = nil
    }

    /// a device that came or went changes no key
    private static func isChanged(_ old: [OMEMODevice], _ new: [OMEMODevice]) -> Bool {
        old.contains { device in
            guard device.hasKey, let now = new.first(where: { $0.id == device.id }) else { return false }
            return now.fingerprint != device.fingerprint || (!now.newFingerprintGroups.isEmpty && now.newFingerprintGroups != device.newFingerprintGroups)
        }
    }
}

extension OMEMOCodeResult {
    var outcome: VerifyOutcome {
        switch self {
        case .unreadable:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.unreadable", defaultValue: "Couldn’t read that code. Ask them to show theirs"))

        case .someoneElse:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.someoneElse", defaultValue: "That code belongs to someone else"))

        case .noMatch:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.noMatch", defaultValue: "No key of theirs matches that code"))

        case .keyChanged:
            VerifyOutcome(kind: .failed, title: OMEMOChatWords.keyChanged)

        case .partly:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.partly", defaultValue: "Some keys were not verified"))

        case .failed:
            VerifyOutcome(kind: .failed, title: String(localized: "Omemo.verify.failed", defaultValue: "Couldn’t verify"))

        case .verified(let count):
            VerifyOutcome(kind: .verified, title: count == 1
                ? String(localized: "Omemo.verify.oneDone", defaultValue: "1 key verified")
                : String(localized: "Omemo.verify.done", defaultValue: "\(count) keys verified."))
        }
    }
}
