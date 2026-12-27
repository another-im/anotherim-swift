import Foundation

/// The user's folders as every device keeps them: the `workspaces` value of the sync store (sync-0.md §7.1), read,
/// merged and written as anotherim-js's state/tags.ts does. The order is this device's own; keys this version does
/// not know stay as they came.
struct TackyWorkspaces: Equatable, Sendable {
    struct Record: Equatable, Sendable {
        let id: String
        var name: String
        var filter: JSONValue
        /// microseconds
        var ts: Double
        fileprivate var raw: [String: JSONValue]

        var home: Home {
            TackyWorkspaces.home(of: filter)
        }

        fileprivate func belongs(to account: String) -> Bool {
            home == .everywhere || home == .account(account.lowercased())
        }

        fileprivate var auto: String {
            filter["auto"].stringValue.trimmingCharacters(in: .whitespaces)
        }

        /// anotherim-js's first window, everything until the user gives it a rule: All is here already
        var isPlainDefault: Bool {
            auto == TackyWorkspaces.defaultAuto && !TackyWorkspaces.ruleKeys.contains { !filter[$0].isNull }
        }

        fileprivate var value: JSONValue {
            .object(raw.merging(["id": .string(id), "name": .string(name), "filter": filter, "ts": .number(ts)]) { $1 })
        }
    }

    /// the stores a folder is written to; this device's copy holds every one
    enum Home: Equatable {
        case everywhere
        case account(String)
        case device
    }

    /// The accounts a filter speaks of, for a chat it leaves out too; none: it is about every account.
    static func accounts(of filter: JSONValue) -> Set<String> {
        var names = filter["accounts"].stringArray + filter["room_categories"].arrayValue.map(\.["acc"].stringValue)
        for picks in [filter["chat_accounts"], filter["exclude_accounts"], filter["picked_on"]["chats"], filter["picked_on"]["exclude"]] {
            names += picks.objectValue.values.flatMap(\.stringArray)
        }
        return Set(names.map { $0.lowercased() }.filter { !$0.isEmpty })
    }

    /// An account's store never learns of another account: a folder of several, or one that leaves an account out, is in none.
    static func home(of filter: JSONValue) -> Home {
        guard filter["skip_accounts"].isNull || filter["skip_accounts"].arrayValue.isEmpty else { return .device }
        let pinned = filter["pins"].arrayValue.map { $0["acc"].stringValue.lowercased() }.filter { !$0.isEmpty }
        let named = accounts(of: filter).union(pinned)
        guard let one = named.first else { return .everywhere }
        return named.count == 1 ? .account(one) : .device
    }

    static let defaultAuto = "default"
    static let ruleKeys = [
        "accounts", "skip_accounts", "types", "skip_types", "domains", "skip_domains", "chats", "exclude", "room_categories",
        "groups", "jid", "kind", "bot", "channel", "muted", "unread", "online"
    ]
    /// a value of the store holds no more bytes (sync-0.md §2)
    static let maxBytes = 16384
    /// a removal is remembered for 180 days
    private static let removedKeep: Double = 180 * 86400 * 1_000_000

    private(set) var records: [Record] = []
    private(set) var removed: [String: Double] = [:]
    /// the workspaces an older version made by itself and the user deleted
    private(set) var gone: [String: Double] = [:]
    private var rest: [String: JSONValue] = [:]

    init() {}

    init?(_ text: String) {
        guard let value = try? JSONValue.parse(text), var top = value.object else { return nil }
        for record in top.removeValue(forKey: "workspaces")?.arrayValue ?? [] {
            let id = record["id"].stringValue
            let name = record["name"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !name.isEmpty, !records.contains(where: { $0.id == id }) else { continue }
            let filter = record["filter"].object == nil ? JSONValue.object([:]) : record["filter"]
            records.append(Record(id: id, name: name, filter: filter, ts: record["ts"].double ?? 0, raw: record.objectValue))
        }
        for item in top.removeValue(forKey: "removed")?.arrayValue ?? [] {
            let id = item["id"].stringValue
            guard !id.isEmpty, let ts = item["ts"].double, ts > 0, !records.contains(where: { $0.id == id }) else { continue }
            removed[id] = max(removed[id] ?? 0, ts)
        }
        for item in top.removeValue(forKey: "gone")?.arrayValue ?? [] {
            let key = item.string ?? item["key"].stringValue
            guard !key.isEmpty, key != Self.defaultAuto else { continue }
            gone[key] = max(gone[key] ?? 0, item["ts"].double ?? 0)
        }
        // the switch is each device's own since anotherim-js 1.5: never sent on
        top["enabled"] = nil
        top["enabled_ts"] = nil
        rest = top
    }

    /// the value as the store holds it: by id, so two devices write the same text
    var published: String {
        text(of: records.sorted { $0.id < $1.id })
    }

    /// the value as this device keeps it: in its own order
    var kept: String {
        text(of: records)
    }

    private func text(of records: [Record]) -> String {
        var top = rest
        top["workspaces"] = .array(records.map(\.value))
        top["removed"] = .array(removed.sorted { $0.key < $1.key }.map { ["id": .string($0.key), "ts": .number($0.value)] })
        top["gone"] = .array(gone.sorted { $0.key < $1.key }.map { ["key": .string($0.key), "ts": .number($0.value)] })
        return JSONValue.object(top).serialized()
    }

    private var stamp: Double {
        (records.map(\.ts) + removed.values + gone.values).max() ?? 0
    }

    /// a stamp later than every one here, whatever this device's clock says
    private func fresh(_ now: Date) -> Double {
        max((now.timeIntervalSince1970 * 1_000_000).rounded(), stamp + 1)
    }

    /// Each folder at its newer version, unless a removal no older names it; the order stays this one's, the other's
    /// new folders after it.
    func merged(with other: TackyWorkspaces, now: Date = Date()) -> TackyWorkspaces {
        let otherIsNewer = other.stamp > stamp || (other.stamp == stamp && other.published > published)
        let (first, second) = otherIsNewer ? (other, self) : (self, other)
        var out = TackyWorkspaces()
        out.rest = first.rest.merging(second.rest) { mine, _ in mine }
        out.gone = gone.merging(other.gone, uniquingKeysWith: max)
        out.removed = removed.merging(other.removed, uniquingKeysWith: max)
        let known = Set(records.map(\.id))
        for id in records.map(\.id) + other.records.map(\.id).filter({ !known.contains($0) }) {
            let one = first.records.first { $0.id == id }
            let two = second.records.first { $0.id == id }
            guard var record = (two?.ts ?? -1) > (one?.ts ?? -1) ? two : one ?? two else { continue }
            if !record.auto.isEmpty, record.auto != Self.defaultAuto, out.gone[record.auto] != nil {
                guard var plain = [one, two].compactMap({ $0 }).first(where: \.auto.isEmpty) else { continue }
                plain.ts = record.ts
                record = plain
            }
            if let removal = out.removed[id], removal >= record.ts { continue }
            out.records.append(record)
            out.removed[id] = nil
        }
        let floor = now.timeIntervalSince1970 * 1_000_000 - Self.removedKeep
        out.removed = out.removed.filter { $0.value >= floor }
        return out
    }

    /// What an account's store is to hold in place of its copy, this list having that copy merged in; nil when it lacks
    /// nothing. Another account's folder is not added, but one there already stays as it is: anotherim-js would put it
    /// back, and the two would write for ever.
    func value(for account: String, over copy: TackyWorkspaces) -> String? {
        let own = records.filter { $0.belongs(to: account) }
        let known = Set(records.map(\.id))
        let lacks = own.contains { record in
            guard let theirs = copy.records.first(where: { $0.id == record.id }) else { return true }
            return theirs.ts < record.ts
        }
        guard lacks || copy.records.contains(where: { !known.contains($0.id) }) else { return nil }
        var out = copy
        let ownIDs = Set(own.map(\.id))
        out.records = own + copy.records.filter { known.contains($0.id) && !ownIDs.contains($0.id) }
        out.removed = removed
        out.gone = gone.filter { key, _ in copy.gone[key] != nil || key.split(separator: " ").dropFirst().first?.lowercased() == account.lowercased() }
        return out.published
    }

    // MARK: - Changes

    /// A new folder without an id, else the one it names; answers its id, nil when it is gone meanwhile. One that is
    /// another account's now, or this device's, goes on under a new id: under the old one it would stay in the stores it left.
    mutating func save(id: String?, name: String, filter: JSONValue, now: Date = Date()) -> String? {
        let ts = fresh(now)
        guard let id else {
            let id = newID()
            records.append(Record(id: id, name: name, filter: filter, ts: ts, raw: [:]))
            return id
        }
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        let home = Self.home(of: filter)
        guard home == .everywhere || home == records[index].home else {
            var raw = records[index].raw
            raw["pins_base"] = nil
            var filter = filter.objectValue
            filter["auto"] = nil
            remove(id, now: now)
            let new = Record(id: newID(), name: name, filter: .object(filter), ts: fresh(now), raw: raw)
            records.insert(new, at: index)
            return new.id
        }
        records[index].name = name
        records[index].filter = filter
        records[index].ts = ts
        return id
    }

    private func newID() -> String {
        while true {
            let id = "t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            if !records.contains(where: { $0.id == id }) { return id }
        }
    }

    /// Forget the folders of an account signed out, those its own copy holds and gives back: nothing is removed there.
    mutating func forget(_ account: String, holding copy: TackyWorkspaces) {
        records.removeAll { record in
            record.home == .account(account.lowercased()) && copy.records.contains { $0.id == record.id && $0.ts >= record.ts }
        }
    }

    mutating func remove(_ id: String, now: Date = Date()) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let ts = fresh(now)
        let auto = records[index].auto
        if !auto.isEmpty, auto != Self.defaultAuto { gone[auto] = ts }
        records.remove(at: index)
        removed[id] = ts
    }

    /// the named ones in that order, the rest after them
    mutating func order(_ ids: [String]) {
        let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        records = records.enumerated()
            .sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }
            .map(\.element)
    }
}

// MARK: - This device's copy and the accounts' ones

/// why a folder was not saved
enum TackyWorkspacesError: LocalizedError {
    case tooLong
    case gone

    var errorDescription: String? {
        switch self {
        case .tooLong: String(localized: "Folder.error.tooLong", defaultValue: "Your folders name too many chats. Take some out and try again")
        case .gone: String(localized: "Folder.error.gone", defaultValue: "This folder was deleted on another device")
        }
    }
}

extension TackyAPI {
    /// This device's own copy, an installation setting as anotherim-js's `windows`: its order, and what an account's
    /// copy lost to another device's write.
    static let foldersSetting = "anotherim_folders"

    /// Read this device's copy, once.
    func readFolders() async throws {
        guard !sync.hasReadFolders else { return }
        let text = try await settingGet(Self.foldersSetting)
        sync.takeReadFolders(TackyWorkspaces(text))
    }

    /// Change the folders: kept here at once, then sent to the accounts they are of in step; the others get them once they are.
    func changeFolders<Answer: Sendable>(_ change: @Sendable (inout TackyWorkspaces) throws -> Answer) async throws -> Answer {
        try await readFolders()
        let (answer, kept) = try sync.changeFolders { list in
            let answer = try change(&list)
            guard list.published.utf8.count <= TackyWorkspaces.maxBytes else { throw TackyWorkspacesError.tooLong }
            return answer
        }
        await settingSet(Self.foldersSetting, value: kept)
        await shareFolders()
        return answer
    }

    /// An account's copy changed or came in step: what it brought is kept here and what it lacks is sent to it. Only
    /// on a device that made or changed a folder; any other just reads.
    func settleFolders() async {
        do { try await readFolders() } catch { return }
        guard sync.hasOwnFolders else { return }
        if let kept = sync.settleFolders() {
            await settingSet(Self.foldersSetting, value: kept)
        }
        await shareFolders()
    }

    private func shareFolders() async {
        for acc in sync.inStep {
            guard let value = sync.foldersToSend(acc) else { continue }
            try? await syncSet(acc, key: Self.workspacesKey, value: value)
        }
    }
}
