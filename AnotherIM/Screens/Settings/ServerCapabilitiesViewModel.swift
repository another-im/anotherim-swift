import SwiftfulRouting
import SwiftUI

@MainActor
final class ServerCapabilitiesViewModel: ObservableObject {
    @Published private(set) var features: [String] = []
    @Published private(set) var identities: [ServerIdentity] = []
    @Published private(set) var software: SoftwareVersion?
    /// `unknown`, `unsupported`, `supported` (`push supported`).
    @Published private(set) var pushSupport = "unknown"
    /// `host:port` from `account get`, or the WebSocket URL; empty when the backend resolves it.
    @Published private(set) var endpoint = ""
    @Published private(set) var isOnline = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    let account: BareJID

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?
    private var softwareRequested = false

    init(appEnv: AppEnvironment, account: BareJID) {
        self.appEnv = appEnv
        self.account = account
    }

    deinit {
        eventsTask?.cancel()
    }

    var pushLabel: String {
        switch pushSupport {
        case "supported": return String(localized: "Settings.Account.capabilities.push.supported", defaultValue: "Supported")
        case "unsupported": return String(localized: "Settings.Account.capabilities.push.unsupported", defaultValue: "Not supported")
        default: return String(localized: "Settings.Account.capabilities.push.unknown", defaultValue: "Unknown")
        }
    }

    func activate() async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        await startEventsIfNeeded(runtime: runtime)
        await reload(runtime: runtime)
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        softwareRequested = false
    }
}

private extension ServerCapabilitiesViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        // This account's connection and features, picked on the runtime.
        let account = account
        let events = await runtime.events { event in
            guard event.account == account else { return false }
            switch event.kind {
            case .capsServerFeatures, .connectionState, .authError, .connError, .disconnected: return true
            default: return false
            }
        }
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                guard event.account == self.account else { continue }

                switch event.kind {
                case .capsServerFeatures(let features, let identities):
                    self.features = features
                    self.identities = identities
                    await self.reloadCapabilities(runtime: runtime)

                case .connectionState(.ready):
                    await self.reload(runtime: runtime)

                case .connectionState, .authError, .connError, .disconnected:
                    self.isOnline = await runtime.state(for: self.account).permitsOnlineActions

                default:
                    break
                }
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        isOnline = await runtime.state(for: account).permitsOnlineActions
        isLoading = true
        defer { isLoading = false }

        if let info = try? await runtime.api.accountGet(account.rawValue) {
            if !info.websocketURL.isEmpty {
                endpoint = info.websocketURL
            } else if !info.host.isEmpty {
                endpoint = info.port > 0 ? "\(info.host):\(info.port)" : info.host
            } else {
                endpoint = ""
            }
        }

        await reloadCapabilities(runtime: runtime)
        pushSupport = (try? await runtime.api.pushSupported(account.rawValue)) ?? "unknown"

        guard !softwareRequested, isOnline else { return }
        softwareRequested = true
        do {
            // A server that refuses or does not answer is an error reply
            // (caps software_version has no `error` field): asked again on
            // the next reload.
            software = try await runtime.api.capsSoftwareVersion(account.rawValue, to: account.domain)
        } catch {
            softwareRequested = false
            software = nil
        }
    }

    /// `caps server_features` and `caps server_identities`: the backend's cached
    /// answer, filled once the session is up.
    func reloadCapabilities(runtime: XMPPRuntime) async {
        do {
            features = try await runtime.api.capsServerFeatures(account.rawValue)
            identities = try await runtime.api.capsServerIdentities(account.rawValue)
            errorMessage = nil
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }
}

enum ServerCapabilityCatalog {
    struct Descriptor {
        let xep: String
        let title: String
    }

    static func descriptor(for feature: String) -> Descriptor? {
        known[feature]
    }

    private static let known: [String: Descriptor] = [
        "http://jabber.org/protocol/disco#info": .init(xep: "XEP-0030", title: "Service Discovery"),
        "http://jabber.org/protocol/pubsub": .init(xep: "XEP-0060", title: "Publish-Subscribe"),
        "jabber:iq:register": .init(xep: "XEP-0077", title: "In-Band Registration"),
        "jabber:iq:version": .init(xep: "XEP-0092", title: "Software Version"),
        "urn:xmpp:receipts": .init(xep: "XEP-0184", title: "Delivery Receipts"),
        "urn:xmpp:blocking": .init(xep: "XEP-0191", title: "Blocking Command"),
        "urn:xmpp:sm:3": .init(xep: "XEP-0198", title: "Stream Management"),
        "urn:xmpp:ping": .init(xep: "XEP-0199", title: "XMPP Ping"),
        "urn:xmpp:time": .init(xep: "XEP-0202", title: "Entity Time"),
        "urn:xmpp:carbons:2": .init(xep: "XEP-0280", title: "Message Carbons"),
        "urn:xmpp:message-correct:0": .init(xep: "XEP-0308", title: "Last Message Correction"),
        "urn:xmpp:mam:2": .init(xep: "XEP-0313", title: "Message Archive Management"),
        "urn:xmpp:chat-markers:0": .init(xep: "XEP-0333", title: "Chat Markers"),
        "urn:xmpp:csi:0": .init(xep: "XEP-0352", title: "Client State Indication"),
        "urn:xmpp:push:0": .init(xep: "XEP-0357", title: "Push Notifications"),
        "urn:xmpp:http:upload:0": .init(xep: "XEP-0363", title: "HTTP File Upload"),
        "urn:xmpp:bookmarks:1": .init(xep: "XEP-0402", title: "PEP Native Bookmarks"),
        "urn:xmpp:message-retract:1": .init(xep: "XEP-0424", title: "Message Retraction"),
        "urn:xmpp:fallback:0": .init(xep: "XEP-0428", title: "Fallback Indication"),
        "urn:xmpp:reactions:0": .init(xep: "XEP-0444", title: "Message Reactions"),
        "urn:xmpp:reply:0": .init(xep: "XEP-0461", title: "Message Replies"),
        "urn:xmpp:sasl:2": .init(xep: "XEP-0388", title: "Extensible SASL Profile"),
        "urn:xmpp:fast:0": .init(xep: "XEP-0484", title: "Fast Authentication Streamlining Tokens")
    ]
}
