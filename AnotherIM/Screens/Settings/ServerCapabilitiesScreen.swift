import AnotherXMPPC
import SwiftfulRouting
import SwiftUI

struct ServerCapabilitiesScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: ServerCapabilitiesViewModel

    init(appEnv: AppEnvironment, account: BareJID) {
        _viewModel = StateObject(wrappedValue: ServerCapabilitiesViewModel(
            appEnv: appEnv,
            account: account
        ))
    }

    var body: some View {
        Form {
            serverSection
            identitiesSection
            capabilitiesSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsAccountCapabilitiesHeader),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.activate()
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}

private extension ServerCapabilitiesScreen {
    var serverSection: some View {
        Section(String(localized: "Settings.Account.capabilities.server")) {
            LabeledContent(
                String(localized: "Settings.Account.capabilities.domain"),
                value: viewModel.account.domain
            )

            if let software = viewModel.software, software.error == nil {
                if let name = software.name, !name.isEmpty {
                    LabeledContent(
                        String(localized: "Settings.Account.capabilities.software"),
                        value: name
                    )
                }
                if let version = software.version, !version.isEmpty {
                    LabeledContent(
                        String(localized: "Settings.Account.capabilities.version"),
                        value: version
                    )
                }
                if let os = software.os, !os.isEmpty {
                    LabeledContent(
                        String(localized: "Settings.Account.capabilities.os"),
                        value: os
                    )
                }
            }

            if let endpoint = viewModel.endpoint {
                LabeledContent(
                    String(localized: "Settings.Account.capabilities.endpoint"),
                    value: "\(endpoint.host):\(endpoint.port)"
                )
                LabeledContent(
                    String(localized: "Settings.Account.capabilities.transport"),
                    value: endpoint.tlsMode == .directTLS
                        ? String(localized: .certificateModeDirectTls)
                        : String(localized: .certificateModeStartTls)
                )
            }
        }
    }

    @ViewBuilder
    var identitiesSection: some View {
        if let capabilities = viewModel.capabilities, !capabilities.identities.isEmpty {
            Section(String(localized: "Settings.Account.capabilities.identities")) {
                ForEach(capabilities.identities) { identity in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(identity.name ?? "\(identity.category) / \(identity.type)")
                            .font(SharedStyle.Fonts.body2)
                        Text("\(identity.category) / \(identity.type)")
                            .font(.caption.monospaced())
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        if let language = identity.language, !language.isEmpty {
                            Text(language)
                                .font(.caption2)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                }
            }
        }
    }

    var capabilitiesSection: some View {
        Section(String(localized: .settingsAccountCapabilitiesHeader)) {
            if let snapshot = viewModel.capabilities {
                if snapshot.pending && !snapshot.ready {
                    ProgressView(String(localized: .settingsAccountCapabilitiesLoading))
                } else if let error = snapshot.error, !snapshot.ready {
                    Text(error.localizedDescription)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else if snapshot.features.isEmpty {
                    Text(String(localized: .settingsAccountCapabilitiesEmpty))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    ForEach(snapshot.features, id: \.self) { feature in
                        capabilityRow(feature)
                    }
                }
            } else {
                Text(String(localized: .settingsAccountCapabilitiesUnavailable))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    func capabilityRow(_ feature: String) -> some View {
        let descriptor = ServerCapabilityCatalog.descriptor(for: feature)
        return HStack(alignment: .top, spacing: SharedStyle.Spacing.default) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(SharedStyle.Colors.Status.green)

            VStack(alignment: .leading, spacing: 3) {
                if let descriptor {
                    Text("\(descriptor.xep) · \(descriptor.title)")
                        .font(SharedStyle.Fonts.body2)
                }
                Text(feature)
                    .font(.caption.monospaced())
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .textSelection(.enabled)
            }
        }
    }
}

@MainActor
final class ServerCapabilitiesViewModel: ObservableObject {
    @Published private(set) var capabilities: ServerCapabilitiesSnapshot?
    @Published private(set) var endpoint: ServerEndpointSnapshot?
    @Published private(set) var software: SoftwareVersionResult?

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
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                guard event.account == self.account else { continue }

                switch event.kind {
                case .softwareVersionResult(let result):
                    if
                        result.jid.isEmpty
                        || result.jid.caseInsensitiveCompare(self.account.domain) == .orderedSame
                    // swiftlint:disable:next opening_brace
                    {
                        self.software = result
                        if result.error != nil {
                            self.softwareRequested = false
                        }
                    }

                case .serverCapabilitiesChanged:
                    self.capabilities = try? await runtime.serverCapabilitiesSnapshot(for: self.account)

                case .sessionReady, .initialSyncComplete, .lifecycleChanged:
                    await self.reload(runtime: runtime)

                default:
                    break
                }
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        capabilities = try? await runtime.serverCapabilitiesSnapshot(for: account)
        endpoint = try? await runtime.serverEndpointSnapshot(for: account)

        guard !softwareRequested, await runtime.state(for: account).permitsOnlineActions else { return }
        softwareRequested = true
        do {
            _ = try await runtime.requestSoftwareVersion(jid: account.domain, account: account)
        } catch {
            softwareRequested = false
            software = SoftwareVersionResult(
                operationID: XMPPOperationID(rawValue: 0),
                error: error as? XMPPError ?? XMPPError.from(code: AXC_STATUS_INTERNAL),
                jid: account.domain,
                name: nil,
                version: nil,
                os: nil
            )
        }
    }
}

private enum ServerCapabilityCatalog {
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
        "urn:xmpp:reply:0": .init(xep: "XEP-0461", title: "Message Replies")
    ]
}
