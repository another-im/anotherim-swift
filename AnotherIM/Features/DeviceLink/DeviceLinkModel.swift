import SwiftUI
import UIKit

@MainActor
final class DeviceLinkModel: ObservableObject {
    @Published private(set) var uri: String?
    @Published private(set) var qrImage: UIImage?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published var copied = false

    let account: BareJID
    private let env: AppEnvironment
    private var task: Task<Void, Never>?
    private var run: UInt64 = 0

    init(env: AppEnvironment, account: BareJID) {
        self.env = env
        self.account = account
    }

    deinit {
        task?.cancel()
    }

    func link() {
        guard !busy else { return }
        guard let api = try? env.api() else {
            error = XMPPError.notRunning.message
            return
        }
        error = nil
        copied = false
        // The old code goes as the new one is asked for, so the QR on screen
        // is never one the server may already have rotated away from.
        uri = nil
        qrImage = nil
        busy = true
        run &+= 1
        let thisRun = run
        let acc = account.rawValue
        task = Task { [weak self] in
            do {
                let link = try await api.accountLinkDevice(acc)
                guard let self, self.run == thisRun else { return }
                self.busy = false
                if link.uri.isEmpty {
                    self.error = String(localized: "DeviceLink.error.empty", defaultValue: "The server answered without a code")
                    return
                }
                self.uri = link.uri
                self.qrImage = QRCodeImage.make(link.uri)
            } catch {
                guard let self, self.run == thisRun else { return }
                self.busy = false
                self.error = error.localizedDescription
            }
        }
    }

    /// A code is for one showing; the next opening starts without one.
    func reset() {
        run &+= 1
        task?.cancel()
        task = nil
        busy = false
        uri = nil
        qrImage = nil
        copied = false
        error = nil
    }
}
