import Foundation

/// The roster's groups as Contacts draws and changes them (web's
/// `views/contacts-sheet.ts`): a section per group, sorted by name, each
/// holding the contacts in it (a contact in two groups is in both), then
/// No group last; a roster with no groups at all is one plain list.
///
/// A group exists while an item carries it (RFC 6121 2.1.2.5), so every
/// change is the contact's whole list of groups again (`roster item`,
/// `TackyAPI.rosterSetGroups`): renaming a group rewrites each of its
/// members, deleting one takes it off each of them, and they all stay in
/// the roster.
enum ContactGroups {
    struct Section: Identifiable, Equatable {
        enum Key: Hashable {
            case group(String)
            case ungrouped
        }

        let key: Key
        let items: [RosterContactSnapshot]

        var id: Key { key }

        /// The group's name; `nil` for No group.
        var group: String? {
            if case .group(let name) = key { return name }
            return nil
        }
    }

    /// What a menu asks for one contact or the members of a group.
    enum Change: Equatable {
        /// Add to group…: beside the groups they are in.
        case add(String)
        /// Move to group…: that group alone.
        case move(String)
        /// Remove from group, from the group's section; Delete group… for each member.
        case remove(String)
        /// Rename group…: the old name replaced by the new one.
        case rename(from: String, to: String)
    }

    /// One `roster item` a change needs.
    struct Write: Equatable {
        let jid: BareJID
        let groups: [String]
    }

    /// Every group the items carry, by name.
    static func names(_ items: [RosterContactSnapshot]) -> [String] {
        normalized(items.flatMap(\.groups))
    }

    /// The sections to draw: the groups, then No group; one section of
    /// everyone, keyed No group, while nobody is in a group.
    static func sections(_ items: [RosterContactSnapshot]) -> [Section] {
        let groups = names(items)
        var sections = groups.map { group in
            Section(key: .group(group), items: members(of: group, in: items))
        }
        let ungrouped = items.filter { normalized($0.groups).isEmpty }
        if !ungrouped.isEmpty || groups.isEmpty {
            sections.append(Section(key: .ungrouped, items: ungrouped))
        }
        return sections
    }

    /// Trimmed, without empties or repeats, sorted as the sections are.
    static func normalized(_ groups: [String]) -> [String] {
        let names = Set(groups.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// A contact's groups after `change`.
    static func apply(_ change: Change, to groups: [String]) -> [String] {
        switch change {
        case .add(let group):
            return normalized(groups + [group])

        case .move(let group):
            return normalized([group])

        case .remove(let group):
            return normalized(groups.filter { !same($0, group) })

        case .rename(let old, let new):
            return normalized(groups.map { same($0, old) ? new : $0 })
        }
    }

    /// The writes `change` needs for `items`: one for each contact whose
    /// groups it changes, none for the others.
    static func writes(_ change: Change, items: [RosterContactSnapshot]) -> [Write] {
        items.compactMap { item in
            let next = apply(change, to: item.groups)
            return next == normalized(item.groups) ? nil : Write(jid: item.jid, groups: next)
        }
    }

    /// The members of `group`, for its section, Rename group… and Delete group….
    static func members(of group: String, in items: [RosterContactSnapshot]) -> [RosterContactSnapshot] {
        items.filter { item in item.groups.contains { same($0, group) } }
    }

    /// A group as an item carries it against a name as drawn: another
    /// client may have stored " Friends", which is headed Friends and must
    /// be found there, renamed and deleted with it.
    private static func same(_ stored: String, _ name: String) -> Bool {
        stored.trimmingCharacters(in: .whitespacesAndNewlines) == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension RosterContactSnapshot {
    /// The same item in other groups: a change sent and not seen in the
    /// roster yet.
    func withGroups(_ groups: [String]) -> RosterContactSnapshot {
        RosterContactSnapshot(jid: jid, name: name, subscription: subscription, ask: ask, approved: approved, groups: groups)
    }
}
