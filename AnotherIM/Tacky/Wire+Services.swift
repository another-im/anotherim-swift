import Foundation

// More of the rows the backend sends (Wire.swift, whose rules hold here):
// OMEMO, calls, data forms, and services and their capabilities.

// MARK: - OMEMO

/// `omemo_trust`: one row of the trust list.
struct OmemoTrustRow: Equatable, Sendable, Identifiable {
    let device: Int
    let active: Bool
    let fingerprint: String
    let newFingerprint: String
    /// `trusted`, `untrusted`, `undecided`, `compromised`, `blind`.
    let trust: String
    let label: String
    /// The member the device belongs to, in a room's list (`trust_list` with the room's JID).
    let jid: String

    var id: Int { device }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue.lowercased()
        device = value["device"].intValue
        active = value["active"].boolValue
        fingerprint = value["fingerprint"].stringValue
        newFingerprint = value["new_fingerprint"].stringValue
        trust = value["trust"].stringValue
        label = value["label"].stringValue
    }
}

// MARK: - Calls

/// `call_row`: a call in flight, as `calls list` reports it.
struct CallRow: Equatable, Sendable, Identifiable {
    let sid: String
    let peer: String
    /// `incoming` / `outgoing` (calls.tcl `list`).
    let direction: String
    let state: String
    let peerRinging: Bool
    let videoLocal: Bool
    let videoRemote: Bool
    let raw: JSONValue

    var id: String { sid }

    init(_ value: JSONValue) {
        sid = value["sid"].stringValue
        peer = value["peer"].stringValue
        direction = value["direction"].stringValue
        state = value["state"].stringValue
        peerRinging = value["peer_ringing"].boolValue
        videoLocal = value["video_local"].boolValue
        videoRemote = value["video_remote"].boolValue
        raw = value
    }
}

// MARK: - Forms (XEP-0004)

struct DataFormOption: Equatable, Sendable {
    let label: String
    let value: String
}

struct DataFormField: Equatable, Sendable, Identifiable {
    let variable: String
    let type: String
    let label: String
    let description: String
    let required: Bool
    let values: [String]
    let options: [DataFormOption]
    /// XEP-0221: the CAPTCHA's `cid` and media type, when the field has one.
    let mediaCID: String
    let mediaType: String

    var id: String { variable }

    init(_ value: JSONValue) {
        variable = value["var"].stringValue.isEmpty ? value["name"].stringValue : value["var"].stringValue
        type = value["type"].stringValue
        label = value["label"].stringValue
        description = value["desc"].stringValue
        required = value["required"].boolValue
        values = value["value"].stringArray
        options = value["options"].arrayValue.map {
            DataFormOption(label: $0["label"].stringValue, value: $0["value"].stringValue)
        }
        mediaCID = value["media"]["cid"].stringValue
        mediaType = value["media"]["type"].stringValue
    }

    var isHidden: Bool { type == "hidden" }
    var isMulti: Bool { type.hasSuffix("-multi") }
    var isBoolean: Bool { type == "boolean" }
    var isPassword: Bool { type == "text-private" }
}

/// `form`: as `register form`, `search form` and `adhoc execute` return it.
struct DataForm: Equatable, Sendable {
    let type: String
    let title: String
    let instructions: String
    let fields: [DataFormField]
    /// The form as received, sent back whole where a method takes `form`.
    let raw: JSONValue

    init(_ value: JSONValue) {
        type = value["type"].stringValue
        title = value["title"].stringValue
        instructions = value["instructions"].stringValue
        fields = value["fields"].arrayValue.map(DataFormField.init)
        raw = value
    }
}

// MARK: - Services and capabilities

/// `service`: one row of `search services`.
struct TackyService: Equatable, Sendable, Identifiable {
    /// One of the service's disco identities.
    struct Identity: Sendable {
        let category: String
        let type: String
        let name: String
    }

    let jid: String
    let name: String
    let category: String
    let type: String
    let features: [String]
    let identities: [Identity]

    var id: String { jid }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        name = value["name"].stringValue
        category = value["category"].stringValue
        type = value["type"].stringValue
        features = value["features"].stringArray
        identities = value["identities"].arrayValue.map {
            Identity(category: $0["category"].stringValue, type: $0["type"].stringValue, name: $0["name"].stringValue)
        }
    }

    static func == (lhs: TackyService, rhs: TackyService) -> Bool {
        lhs.jid == rhs.jid && lhs.name == rhs.name && lhs.category == rhs.category && lhs.type == rhs.type
            && lhs.features == rhs.features && lhs.identities.map(\.category) == rhs.identities.map(\.category)
            && lhs.identities.map(\.type) == rhs.identities.map(\.type)
    }

    var isDirectory: Bool { features.contains("jabber:iq:search") }
    var isGateway: Bool { category == "gateway" || identities.contains { $0.category == "gateway" } }
}

/// `caps server_identities` rows.
struct ServerIdentity: Equatable, Sendable {
    let category: String
    let type: String
    let name: String

    init(_ value: JSONValue) {
        category = value["category"].stringValue
        type = value["type"].stringValue
        name = value["name"].stringValue
    }
}

/// `caps software_version {acc, to}`: the schema's CapsSoftwareVersionReply,
/// `{name, os, version}`. A refusal or a timeout is an error reply, which
/// `TackyAPI.capsSoftwareVersion` throws; there is no `error` field any more.
struct SoftwareVersion: Equatable, Sendable {
    let name: String
    let version: String
    let os: String

    init(_ value: JSONValue) {
        name = value["name"].stringValue
        version = value["version"].stringValue
        os = value["os"].stringValue
    }
}
