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

    /// whether a copy misses a folder, a newer version of one or a removal that is known here
    func isAhead(of copy: TackyWorkspaces) -> Bool {
        records.contains { record in
            guard let theirs = copy.records.first(where: { $0.id == record.id }) else { return true }
            return theirs.ts < record.ts
        } || copy.records.contains { theirs in !records.contains { $0.id == theirs.id } }
    }

    // MARK: - Changes

    /// a new folder without an id, else the one it names; answers its id, nil when it is gone meanwhile
    mutating func save(id: String?, name: String, filter: JSONValue, now: Date = Date()) -> String? {
        let ts = fresh(now)
        guard let id else {
            let id = "t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            guard !records.contains(where: { $0.id == id }) else { return save(id: nil, name: name, filter: filter, now: now) }
            records.append(Record(id: id, name: name, filter: filter, ts: ts, raw: [:]))
            return id
        }
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        records[index].name = name
        records[index].filter = filter
        records[index].ts = ts
        return id
    }

    mutating func remove(_ id: String, now: Date = Date()) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let ts = fresh(now)
        let auto = records[index].auto
        if !auto.isEmpty, auto != Self.defaultAuto { gone[auto] = ts }
        records.remove(at: index)
        removed[id] = ts
    }

    /// out of this list alone: nothing says they were removed
    mutating func drop(_ ids: Set<String>) {
        records.removeAll { ids.contains($0.id) }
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

/// why an account's folders and this device's are not one list
enum FoldersApart: String {
    /// the user's choice
    case off
    /// just signed in, and not answered yet
    case asked
}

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

    /// The accounts kept apart, an installation setting: it is read with the folders and written before the account is there.
    static let foldersApartSetting = "anotherim_folders_apart"

    /// Read this device's copy and the accounts kept apart from it, once.
    func readFolders() async throws {
        guard !sync.hasReadFolders else { return }
        let text = try await settingGet(Self.foldersSetting)
        let apart = try? JSONValue.parse(try await settingGet(Self.foldersApartSetting))
        sync.takeReadFolders(TackyWorkspaces(text), apart: (apart?.objectValue ?? [:]).compactMapValues { FoldersApart(rawValue: $0.stringValue) })
    }

    func setFoldersApart(_ acc: String, _ apart: FoldersApart?) async {
        if sync.setFoldersApart(acc, apart) { await keepFoldersApart() }
    }

    func keepFoldersApart() async {
        await settingSet(Self.foldersApartSetting, value: JSONValue.object(sync.allFoldersApart.mapValues { .string($0.rawValue) }).serialized())
    }

    /// Before an account is added: with another one and a folder here its store is left alone until the user answered.
    func holdFolders(_ acc: String) async throws {
        try await readFolders()
        let others = try await accountList().filter { $0.caseInsensitiveCompare(acc) != .orderedSame }
        for other in others { await syncEnsureLoaded(other) }
        await setFoldersApart(acc, others.isEmpty || Self.workspaceTags(sync.folders).isEmpty ? nil : .asked)
    }

    /// The user's choice for an account; on, the two lists are one from here on, on a device that only read them too.
    func setFoldersSync(_ acc: String, on isOn: Bool) async throws {
        try await readFolders()
        await setFoldersApart(acc, isOn ? nil : .off)
        if isOn { try await changeFolders { _ in } }
    }

    /// Change the folders: kept here at once, then sent to every account in step that syncs them; the others get them once they are.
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
        let list = sync.folders
        for acc in sync.inStep where sync.foldersApart(acc) == nil {
            let copy = sync.value(acc, Self.workspacesKey).flatMap { TackyWorkspaces($0.value) } ?? TackyWorkspaces()
            guard list.isAhead(of: copy) else { continue }
            try? await syncSet(acc, key: Self.workspacesKey, value: list.published)
        }
    }
}
