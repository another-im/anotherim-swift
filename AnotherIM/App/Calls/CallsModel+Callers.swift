import Foundation

// who calls: the roster's names and the call tier's mirror of it, and the words the screen is told

extension CallsModel {
    /// a short line on the call's screen, gone after a few seconds
    func showNotice(_ text: String) {
        guard let call else { return }
        update(call.id) { $0.notice = text }
        let sid = call.id
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.update(sid) { $0.notice = nil }
        }
    }

    /// The name the chats show: the roster's, else the nick, or the bare JID; the mirror's in the call tier.
    func contactName(_ peer: BareJID, account: BareJID) async -> String {
        var nick = ""
        if await rosterRows(account) != nil, callers.accounts[account.rawValue.lowercased()]?[peer.rawValue.lowercased()]?.isEmpty != false {
            nick = await readNick(peer.rawValue, account: account) ?? ""
        }
        return nick.isEmpty ? callers.name(peer.rawValue, account: account.rawValue) ?? peer.rawValue : nick
    }

    /// `author get`: the nick someone publishes or their messages carry, '' for none, kept for the call tier where they
    /// are a contact; nil when it is not served. An incoming call waits for it, as for the roster.
    @discardableResult
    func readNick(_ peer: String, account: BareJID) async -> String? {
        let jid = peer.lowercased()
        guard let names = try? await api.authorGet(account.rawValue, chat: jid, timeout: .seconds(2)) else { return nil }
        let name = (names[jid] ?? "").withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        let nick = name.lowercased() == jid ? "" : name
        let key = account.rawValue.lowercased()
        if callers.accounts[key]?[jid]?.isEmpty == true, callers.nicks[key]?[jid] != nick {
            callers.nicks[key, default: [:]][jid] = nick
            saveCallers()
        }
        return nick
    }

    /// the contacts with no name the mirror has not asked about, one after another
    private func readMissingNicks(_ account: BareJID) async {
        for jid in callers.unnamed(account: account.rawValue) where callers.nicks[account.rawValue.lowercased()]?[jid] == nil {
            guard await readNick(jid, account: account) != nil else { return }
        }
    }

    /// A roster item of the account. In the call tier, where the roster cannot be read, the mirror says; an account
    /// whose roster was never read is let ring, as declining every contact would be worse.
    func isKnownContact(_ peer: BareJID, account: BareJID) async -> Bool {
        if peer == account { return true }
        await rosterRows(account)
        return callers.isKnown(peer.rawValue, account: account.rawValue) ?? true
    }

    /// a burst of roster pushes is one read, maybe two, beside the events and not in their way
    func readRosterSoon(_ account: BareJID) {
        guard rosterReads[account] == nil else {
            rosterReads[account] = true
            return
        }
        rosterReads[account] = false
        Task { [weak self] in
            var again = true
            while again, let model = self {
                if await model.rosterRows(account) != nil { await model.readMissingNicks(account) }
                again = model.rosterReads[account] == true
                model.rosterReads[account] = again ? false : nil
            }
        }
    }

    /// `roster get`, the mirror kept with what it answers; nil when the roster is not served (storage `call`) or the
    /// request failed. An incoming call waits for it, so past 2 s the mirror says.
    @discardableResult
    func rosterRows(_ account: BareJID) async -> [RosterItem]? {
        guard let rows = try? await api.rosterGet(account.rawValue, timeout: .seconds(2)) else { return nil }
        var mirror = callers
        mirror.set(account: account.rawValue, rows: rows)
        if mirror != callers {
            callers = mirror
            saveCallers()
        }
        return rows
    }

    func saveCallers() {
        do {
            try callers.save(to: callersURL)
        } catch {
            log("caller mirror not saved", error: error)
        }
    }

    /// The store is gone: nothing of its roster stays on the device.
    func forgetCallers() {
        callers = CallerMirror()
        saveCallers()
    }
}
