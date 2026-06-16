import another_xmpp
import SwiftUI

private enum LoginError: LocalizedError {
    case failed(String)
    case streamClosed

    var errorDescription: String? {
        switch self {
        case let .failed(reason):
            return Self.displayText(from: reason)

        case .streamClosed:
            return L10n.Login.error
        }
    }

    private static func displayText(from reason: String) -> String {
        if let text = xmlTextContent(from: reason) {
            return text
        }

        let lowercasedReason = reason.lowercased()

        if lowercasedReason.contains("not-authorized") {
            return "Invalid username or password"
        }

        if lowercasedReason.contains("certificate trust") {
            return "Certificate trust approval is not supported yet"
        }

        return L10n.Login.error
    }

    private static func xmlTextContent(from reason: String) -> String? {
        guard
            let textRange = reason.range(of: "<text"),
            let openIndex = reason[textRange.upperBound...].firstIndex(of: ">"),
            let closeRange = reason[openIndex...].range(of: "</text>")
        else {
            return nil
        }

        let contentStartIndex = reason.index(after: openIndex)
        let content = reason[contentStartIndex ..< closeRange.lowerBound]
        let text = String(content).trimmingCharacters(in: .whitespacesAndNewlines)

        return text.isEmpty ? nil : text
    }
}

@MainActor
final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    @Published var errorText: String?
    @Published var isLoading = false

    private let services: AppServices

    var isInputValid: Bool {
        Self.makeBareJid(from: jidText) != nil && !password.isEmpty
    }

    init(services: AppServices) {
        self.services = services
    }

    func login() async {
        guard let bareJid = Self.makeBareJid(from: jidText), !password.isEmpty else {
            return
        }

        errorText = nil
        isLoading = true

        do {
            let client = try services.makeLoginClient(
                bareJid: bareJid,
                password: password
            )
            try await authenticate(client)
            try await services.completeLogin(
                bareJid: bareJid,
                password: password
            )
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? L10n.Login.error
            isLoading = false
        }
    }

    private func authenticate(_ client: XMPPClientProto) async throws {
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            switch event {
            case .connection(.online):
                await client.dispatch(.disconnect)
                return

            case let .connection(.failed(reason)):
                await client.dispatch(.disconnect)
                throw LoginError.failed(reason)

            case let .connection(.disconnected(reason)):
                await client.dispatch(.disconnect)
                throw LoginError.failed(reason)

            case let .security(.certificateTrustApprovalRequested(challenge)):
                await client.dispatch(.security(.rejectCertificate(challengeId: challenge.id)))
                throw LoginError.failed("Certificate trust approval is not wired yet")

            default:
                break
            }
        }

        await client.dispatch(.disconnect)
        throw LoginError.streamClosed
    }

    private static func makeBareJid(from text: String) -> BareJID? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareJid = try? BareJID(trimmedText)

        guard bareJid?.localpart != nil else {
            return nil
        }

        return bareJid
    }
}
