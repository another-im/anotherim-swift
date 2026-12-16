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

    /// The roster name, or the bare JID; the mirror's in the call tier.
    func contactName(_ peer: BareJID, account: BareJID) async -> String {
        await rosterRows(account)
        return callers.name(peer.rawValue, account: account.rawValue) ?? peer.rawValue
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
                await model.rosterRows(account)
                again = model.rosterReads[account] == true
                model.rosterReads[account] = again ? false : nil
            }
        }
    }

    /// `roster get`, the mirror kept with what it answers; nil when the roster is not served (storage `call`) or the
    /// request failed.
    @discardableResult
    func rosterRows(_ account: BareJID) async -> [RosterItem]? {
        guard let rows = try? await api.rosterGet(account.rawValue) else { return nil }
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

    /// The backend's own lines about a call (`log read`), into the device log: a pushed call it ended before ringing
    /// says why only there. Nothing where no log file is kept.
    func readBackendLog(about sid: String) {
        Task { [weak self] in
            guard let self, let tail = try? await api.logRead(lines: 400) else { return }
            let lines = tail.text.split(separator: "\n").filter { $0.contains(sid) }.suffix(12)
            if lines.isEmpty {
                log("backend log says nothing of the call", sid: sid, message: tail.path.isEmpty ? "no log file" : "\(tail.path): \(tail.text.count) chars read")
            }
            for line in lines {
                log("backend log", sid: sid, message: String(line.prefix(400)))
            }
        }
    }
}
