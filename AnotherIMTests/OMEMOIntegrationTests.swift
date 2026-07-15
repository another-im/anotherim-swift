@testable import AnotherIM
import AnotherXMPPC
import XCTest

final class OMEMOIntegrationTests: XCTestCase {
    func testProtocolPolicyAndTrustMappingsCoverPublicCAPI() {
        XCTAssertEqual(OMEMOProtocol(AXC_OMEMO_PROTOCOL_NONE), .none)
        XCTAssertEqual(OMEMOProtocol(AXC_OMEMO_PROTOCOL_OMEMO1), .omemo1)
        XCTAssertEqual(OMEMOProtocol(AXC_OMEMO_PROTOCOL_OMEMO2), .omemo2)
        XCTAssertEqual(OMEMOPolicy(AXC_OMEMO_POLICY_PLAINTEXT), .plaintext)
        XCTAssertEqual(OMEMOPolicy(AXC_OMEMO_POLICY_PREFER_ENCRYPTED), .preferEncrypted)
        XCTAssertEqual(OMEMOPolicy(AXC_OMEMO_POLICY_REQUIRE_ENCRYPTED), .requireEncrypted)
        XCTAssertEqual(OMEMOTrust(AXC_OMEMO_TRUST_UNKNOWN), .unknown)
        XCTAssertEqual(OMEMOTrust(AXC_OMEMO_TRUST_TRUSTED), .trusted)
        XCTAssertEqual(OMEMOTrust(AXC_OMEMO_TRUST_DISTRUSTED), .distrusted)
    }

    func testRequiredEncryptionBlocksUntilSessionIsReady() throws {
        let jid = try BareJID("friend@example.org")
        let unavailable = dialog(
            jid: jid,
            status: .requiredUnavailable,
            policy: .requireEncrypted
        )
        let untrusted = dialog(
            jid: jid,
            status: .untrustedIdentity,
            policy: .requireEncrypted
        )
        let readyOMEMO1 = dialog(
            jid: jid,
            status: .readyOMEMO1,
            policy: .requireEncrypted
        )
        let readyOMEMO2 = dialog(
            jid: jid,
            status: .readyOMEMO2,
            policy: .requireEncrypted
        )

        XCTAssertFalse(unavailable.permitsSending)
        XCTAssertFalse(untrusted.permitsSending)
        XCTAssertTrue(readyOMEMO1.permitsSending)
        XCTAssertTrue(readyOMEMO2.permitsSending)
    }

    func testPlaintextRequiresExplicitPlaintextPolicy() throws {
        let jid = try BareJID("friend@example.org")
        XCTAssertTrue(dialog(jid: jid, status: .disabled, policy: .plaintext).permitsSending)
        XCTAssertFalse(dialog(jid: jid, status: .disabled, policy: .preferEncrypted).permitsSending)
        XCTAssertFalse(dialog(jid: jid, status: .noDevices, policy: .preferEncrypted).permitsSending)
    }

    func testPlaintextFallbackMatchesCActionPreconditions() throws {
        let jid = try BareJID("friend@example.org")
        let snapshot = dialog(
            jid: jid,
            status: .fetchingBundles,
            policy: .preferEncrypted
        )
        let pending = outboundMessage(
            jid: jid,
            delivery: .pending,
            encryption: .omemo2
        )
        let failed = outboundMessage(
            jid: jid,
            delivery: .failed,
            encryption: .omemo2
        )

        XCTAssertTrue(pending.permitsOMEMOPlaintextFallback(
            effectivePolicy: snapshot.effectivePolicy
        ))
        XCTAssertFalse(failed.permitsOMEMOPlaintextFallback(
            effectivePolicy: snapshot.effectivePolicy
        ))
        XCTAssertFalse(pending.permitsOMEMOPlaintextFallback(
            effectivePolicy: .requireEncrypted
        ))
        XCTAssertFalse(pending.permitsPlaintextRetry)

        let failedPlaintext = outboundMessage(
            jid: jid,
            delivery: .failed,
            encryption: .none
        )
        XCTAssertTrue(failedPlaintext.permitsPlaintextRetry)
    }

    func testPendingDecryptReplacesPlaceholderInPlace() throws {
        let jid = try BareJID("friend@example.org")
        let placeholder = message(
            jid: jid,
            body: nil,
            encryption: .notForThisDevice
        )
        let decrypted = message(
            jid: jid,
            body: "decrypted",
            encryption: .decrypted
        )

        let merged = mergeMessageSnapshots([placeholder], with: [decrypted])

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].localID, "stable-local-id")
        XCTAssertEqual(merged[0].body, "decrypted")
        XCTAssertEqual(merged[0].encryption, .decrypted)
    }

    private func dialog(
        jid: BareJID,
        status: OMEMODialogStatus,
        policy: OMEMOPolicy
    ) -> OMEMODialogSnapshot {
        OMEMODialogSnapshot(
            jid: jid,
            revision: 1,
            status: status,
            trustedCount: 0,
            unknownCount: 0,
            distrustedCount: 0,
            missingBundleCount: 0,
            effectiveProtocol: .none,
            effectivePolicy: policy,
            lastError: nil
        )
    }

    private func outboundMessage(
        jid: BareJID,
        delivery: MessageDeliveryState,
        encryption: MessageEncryptionState
    ) -> MessageSnapshot {
        MessageSnapshot(
            localID: "outbound-local-id",
            dialogJID: jid,
            source: .direct,
            direction: .outbound,
            kind: .chat,
            encryption: encryption,
            delivery: delivery,
            fromJID: "owner@example.org",
            toJID: jid.rawValue,
            body: "message",
            clientTimestamp: 1,
            serverTimestamp: 0,
            archiveSequence: 0
        )
    }

    private func message(
        jid: BareJID,
        body: String?,
        encryption: MessageEncryptionState
    ) -> MessageSnapshot {
        MessageSnapshot(
            localID: "stable-local-id",
            dialogJID: jid,
            source: .mam,
            direction: .inbound,
            kind: .chat,
            encryption: encryption,
            delivery: .archived,
            fromJID: jid.rawValue,
            toJID: "owner@example.org",
            body: body,
            clientTimestamp: 1,
            serverTimestamp: 2,
            archiveSequence: 3
        )
    }
}
