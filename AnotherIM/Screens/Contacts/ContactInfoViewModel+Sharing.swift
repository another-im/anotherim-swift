import Foundation

/// What each of you sees of the other's status, as the contact page's
/// switches (anotherim-js contact-info.ts `#sharingCard`, RFC 6121), and the
/// time where they are.
extension ContactInfoViewModel {
    /// "See their status" is on: granted, or our request on its way.
    var seesTheirStatus: Bool {
        receivesPresence || isAskingToSee
    }

    /// Our request to see theirs is unanswered.
    var isAskingToSee: Bool {
        hasOutgoingRequest && !receivesPresence
    }

    /// "Allow them to see my status" is on: shared, or approved ahead of their asking.
    var allowsMyStatus: Bool {
        sharesPresence || rosterItem?.approved == true
    }

    /// The share switch's second line: their request waiting, or ours approved ahead.
    var shareSubtitle: String? {
        if hasIncomingRequest, !sharesPresence {
            // The line they sent with it, as Conversations and Dino show it.
            if !requestLine.isEmpty {
                return String(localized: "ContactInfo.sharing.theyAskSaying", defaultValue: "They ask to see your status: “\(requestLine)”")
            }
            return String(localized: "ContactInfo.sharing.theyAsk", defaultValue: "They ask to see your status.")
        }
        if rosterItem?.approved == true, !sharesPresence {
            return String(localized: "ContactInfo.sharing.preapproved", defaultValue: "They will see your status as soon as they ask.")
        }
        return nil
    }

    /// "See their status" on: `roster subscribe`; off while asking, the
    /// request withdrawn (`unsubscribe`). Stopping a granted one is the
    /// screen's, after it asked.
    func setSeesTheirStatus(_ on: Bool) async {
        if on {
            await requestSubscription()
        } else {
            await stopSeeing()
        }
    }

    /// `roster unsubscribe`: our request withdrawn, or their status no longer received.
    func stopSeeing() async {
        await perform { runtime in
            await runtime.api.rosterUnsubscribe(self.owner.rawValue, jid: self.peerJID.rawValue)
        }
    }

    /// "Allow them to see my status" on: their request approved, else
    /// approved ahead of one (`roster preapprove`), which a server without
    /// pre-approval refuses: then they have to ask first, and the page says so.
    func allowMyStatus() async {
        if hasIncomingRequest {
            await approveSubscription()
            return
        }
        await perform { runtime in
            do {
                try await runtime.api.rosterPreapprove(self.owner.rawValue, jid: self.peerJID.rawValue)
            } catch TackyError.backend(_) {
                throw ContactSharingError.noPreapproval
            }
        }
    }

    /// The time where they are, asked of their devices in the order they
    /// were last used until one tells it (XEP-0202, `caps time`); once a
    /// connection, and only of a contact, whom our client answers too.
    func askLocalTime(runtime: XMPPRuntime) async {
        guard !localTimeAsked, !isSelf, isInRoster, connection.permitsOnlineActions else { return }
        localTimeAsked = true
        for device in devices.prefix(3) {
            let full = device.resource.isEmpty ? peerJID.rawValue : "\(peerJID.rawValue)/\(device.resource)"
            if let reply = try? await runtime.api.capsTime(owner.rawValue, to: full), let time = ContactLocalTime(reply) {
                localTime = time
                return
            }
        }
    }
}

/// Why "Allow them to see my status" could not be turned on.
enum ContactSharingError: LocalizedError {
    case noPreapproval

    var errorDescription: String? {
        String(
            localized: "ContactInfo.sharing.noPreapproval",
            defaultValue: "Your server shares your status only once they ask. Ask to see theirs first."
        )
    }
}
