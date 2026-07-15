import another_xmpp
import Foundation

struct CallAdmissionSettingsSnapshot {
    var disabledAccounts: Set<BareJID> = []
    var blockedContacts: Set<CallAdmissionContactKey> = []

    func allows(owner: BareJID, peer: BareJID) -> Bool {
        !disabledAccounts.contains(owner)
            && !blockedContacts.contains(.init(owner: owner, contact: peer))
    }
}

struct CallAdmissionFilter {
    var settings = CallAdmissionSettingsSnapshot()

    func shouldRing(owner: BareJID, peer: BareJID, media _: JingleMedia) -> Bool {
        settings.allows(owner: owner, peer: peer)
    }
}

struct CallAdmissionContactKey: Hashable {
    let owner: BareJID
    let contact: BareJID
}
