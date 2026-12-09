import Foundation

/// What a service says of registering with it (XEP-0077): its form, or that
/// the account is registered (`gateway registration` and `gateway register`).
struct GatewayRegistration: Equatable, Sendable {
    let registered: Bool
    let form: DataForm?
    /// XEP-0231 pictures the form's fields name (a QR code), by field var.
    let media: [String: Data]
    let instructions: String
    /// `register` only: the gateway's words on the round that carried the next form.
    let error: String
    /// A web page the gateway sends the user to instead (XEP-0066).
    let url: String

    init(_ value: JSONValue) {
        registered = value["registered"].boolValue
        let form = value["form"]
        self.form = form.objectValue.isEmpty ? nil : DataForm(form)
        media = value["media"].objectValue.compactMapValues { Data(base64Encoded: $0["data"].stringValue) }
        instructions = value["instructions"].stringValue
        error = value["error"].stringValue
        url = value["url"].stringValue
    }
}

extension TackyAPI {
    func gatewayRegistration(_ acc: String, jid: String) async throws -> GatewayRegistration {
        GatewayRegistration(try await backend.request(TackyWire.Gateway.registration(acc: acc, jid: jid)))
    }

    func gatewayRegister(_ acc: String, jid: String, form: DataForm, values: [String: JSONValue]) async throws -> GatewayRegistration {
        GatewayRegistration(try await backend.request(TackyWire.Gateway.register(
            acc: acc, form: form.raw.objectValue, jid: jid, values: values
        )))
    }

    func gatewayUnregister(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Gateway.unregister(acc: acc, jid: jid))
    }

    /// The JID the gateway gives what the user typed (jabber:iq:gateway).
    func gatewayTranslate(_ acc: String, jid: String, address: String) async throws -> String {
        try await backend.request(TackyWire.Gateway.translate(acc: acc, address: address, jid: jid)).stringValue
    }
}
