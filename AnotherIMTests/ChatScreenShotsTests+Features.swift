import SwiftUI
import XCTest
@testable import AnotherIM

/// The features drawn into the rebuilt chat, for the eye: pins, search, the timer, View XML, a contact request,
/// sounds.
extension ChatScreenShotsTests {
    func testThePins() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        try await Task.sleep(for: .milliseconds(500))
        let stamp = { (minutes: Int64) in self.base + minutes * self.minute }
        model.pins.set([ChatPin(at: (stamp(9) + minute) / 1_000_000, id: "r9", messageId: "r9", timestamp: stamp(9))])
        model.pins.setShared([ChatPin(at: (stamp(6) + minute / 2) / 1_000_000, id: "r6", messageId: "r6", timestamp: stamp(6), by: "ann@example.org")])
        try await Task.sleep(for: .milliseconds(300))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("pins-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
            try await shoot("pins-list-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 500)) {
                ChatPinnedList(pins: model.pins, window: model.pinnedRows, onGoto: { _ in })
            }
        }
        model.stop()
    }

    func testTheSearch() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        model.search.open()
        model.search.query = "train"
        model.search.run()
        await waitUntil { await MainActor.run { model.search.index >= 0 } }
        try await Task.sleep(for: .milliseconds(300))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("search-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    /// the rows whose words hold `query`, newest first, each with where it matched in code points
    nonisolated static func searchPage(_ rows: [JSONValue], query: String) -> JSONValue {
        let hits = rows.reversed().compactMap { row -> JSONValue? in
            let body = row["content"]["body"].stringValue
            guard let found = body.range(of: query, options: .caseInsensitive) else { return nil }
            let offset = body.unicodeScalars.distance(from: body.unicodeScalars.startIndex, to: found.lowerBound)
            var fields = row.objectValue
            var content = row["content"].objectValue
            content["matches"] = [["offset": .number(Double(offset)), "length": .number(Double(query.unicodeScalars.count))]]
            fields["content"] = .object(content)
            return .object(fields)
        }
        return ["messages": .array(hits), "complete": true, "last": 0]
    }

    func testTheTimer() async throws {
        let day: JSONValue = 86400
        let timed = rows().enumerated().map { index, row -> JSONValue in
            guard index >= 6 else { return row }
            var fields = row.objectValue
            fields["ttl"] = day
            if index == 7 { fields["expires_at"] = .number(Double(Int64(Date().timeIntervalSince1970 + 30000) * 1_000_000)) }
            return .object(fields)
        }
        let (env, model) = try await makeModel(rows: timed, answers: ["ephemeral get_timer": day])
        await waitUntil { await MainActor.run { model.messages.count == timed.count && model.disappearing.seconds > 0 } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("timer-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheXML() async throws {
        let (env, _) = try await makeModel()
        let stanza = #"<message xmlns="jabber:client" from="ann@example.org/phone" to="me@example.org" type="chat" id="r6">"#
            + #"<body>Bahnhofstraße 12, second floor</body><active xmlns="http://jabber.org/protocol/chatstates"/>"#
            + #"<origin-id xmlns="urn:xmpp:sid:0" id="5f1c"/></message>"#
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("xml-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 600)) {
                ChatXMLSheet(load: { stanza })
            }
        }
    }

    func testTheRequest() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        transport.emit("roster", "Subscribe", [
            "acc": .string(owner.rawValue), "jid": .string(peer.rawValue), "type": "subscribe", "nick": "Ann Lee",
            "status": "Hi, it's Ann from the book club"
        ])
        await waitUntil { await MainActor.run { model.contactRequest.asking != nil } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("request-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheAudio() async throws {
        let voice: JSONValue = [
            "type": "audio", "kind": "voice", "name": "voice.m4a", "mime": "audio/mp4", "size": 48200, "duration": 14000,
            "url": "https://upload.example.org/voice.m4a"
        ]
        let track: JSONValue = [
            "type": "audio", "name": "Morning Train (live at the Bahnhof, 2026 remaster).mp3", "mime": "audio/mpeg", "size": 6_400_000,
            "url": "https://upload.example.org/track.mp3"
        ]
        let audio = rows().prefix(5) + [
            row(11, body: "", extra: ["content": ["type": "media", "body": "", "attachments": [voice]]]),
            row(12, outgoing: true, body: "", extra: ["content": ["type": "media", "body": "", "attachments": [track]]])
        ]
        let (env, model) = try await makeModel(rows: Array(audio))
        await waitUntil { await MainActor.run { model.messages.count == audio.count } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("audio-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheHistory() async throws {
        let stamp = Double(base + 6 * minute)
        let (env, _) = try await makeModel(answers: ["message revisions": [
            ["kind": "original", "body": "Bahnhofstrasse 12, second flor", "encryption": "omemo", "timestamp": .number(stamp), "attachments": []],
            ["kind": "edit", "body": "Bahnhofstraße 12, second floor", "encryption": "omemo", "timestamp": .number(stamp + 60_000_000), "attachments": []]
        ]])
        let api = try env.api()
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("history-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 500)) {
                ChatHistorySheet(load: { try await api.messageRevisions(self.owner.rawValue, chat: "ann@example.org", id: "r6") })
            }
        }
    }
}
