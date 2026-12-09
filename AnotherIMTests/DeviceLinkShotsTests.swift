import SwiftUI
import XCTest
@testable import AnotherIM

private let linkAccount = "me@example.org"
private let linkURI = "xmpp:me@example.org?login;fast=AbCdEfGhIjKlMnOpQrStUvWxYz0123456789"

/// "Link a device" and the sign-in's QR screen drawn from a fake server's answers (UIShots.swift).
@MainActor
final class DeviceLinkShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "DeviceLinkShotsTests (off)")
    }

    private func environment() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account link_device": return ["uri": .string(linkURI)]
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    func testLinkADevice() async throws {
        let env = try await environment()
        let account = try BareJID(linkAccount)
        try await UIShots.shoot("devicelink/sheet", env: env, size: CGSize(width: 393, height: 760)) {
            DeviceLinkSheet(env: env, account: account)
        }
    }

    func testTheCodeShown() async throws {
        let env = try await environment()
        let model = DeviceLinkModel(env: env, account: try BareJID(linkAccount))
        model.link()
        await UIShots.until { model.uri != nil }
        XCTAssertEqual(model.uri, linkURI)
        XCTAssertNotNil(model.qrImage)
        try await UIShots.shoot("devicelink/sheet-code", env: env, size: CGSize(width: 393, height: 800)) {
            DeviceLinkSheet(model: model)
        }
    }

    func testSignInWithACode() async throws {
        let env = try await environment()
        try await UIShots.shoot("devicelink/scan", env: env, size: CGSize(width: 393, height: 800)) {
            NavigationStack { DeviceLinkScanScreen(env: env) }
        }
    }
}
