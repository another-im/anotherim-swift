import Foundation

/// Where the workspaces are kept: on this installation alone, as anotherim-js keeps its windows
/// (state/tags.ts). One JSON value of the setting `windows`,
/// `{"value": {"workspaces": [{"id", "name", "filter", "ts"}]}}`, in the workspaces' order, and the
/// one in front in the setting `tags_active`. Nothing of them is written to an account's sync store.
enum ChatWorkspaceStore {
    static let setting = "windows"
    static let activeSetting = "tags_active"

    /// the workspaces a setting's value holds; one with no id or no name, or an id met before, is dropped
    static func workspaces(_ raw: String) -> [ChatWorkspace] {
        var seen: Set<String> = []
        return records(raw).compactMap { record in
            guard let workspace = ChatWorkspace(record), seen.insert(workspace.id).inserted else { return nil }
            return workspace
        }
    }

    /// The value with a workspace made (no `id`) or its name and rules replaced, and that workspace's
    /// id. `newID` gives a new one's: `t` and eight hex digits, as anotherim-js makes them.
    static func saving(
        _ raw: String,
        id: String?,
        name: String,
        filter: [String: JSONValue],
        at now: Date = Date(),
        newID: () -> String = { "t" + String(format: "%08x", UInt32.random(in: .min ... .max)) }
    ) -> (raw: String, id: String) {
        var list = records(raw)
        // a write is stamped after everything the value holds, in microseconds
        let newest = list.map { $0["ts"].int64Value }.max() ?? 0
        let stamp = max(Int64(now.timeIntervalSince1970 * 1_000_000), newest + 1)
        let saved = id ?? newID()
        var record = list.first { $0["id"].string == saved }?.objectValue ?? [:]
        record["id"] = .string(saved)
        record["name"] = .string(name)
        record["filter"] = .object(filter)
        record["ts"] = .number(Double(stamp))
        if let index = list.firstIndex(where: { $0["id"].string == saved }) {
            list[index] = .object(record)
        } else {
            list.append(.object(record))
        }
        return (written(raw, list), saved)
    }

    static func removing(_ raw: String, id: String) -> String {
        written(raw, records(raw).filter { $0["id"].string != id })
    }

    private static func records(_ raw: String) -> [JSONValue] {
        (try? JSONValue.parse(raw))?["value"]["workspaces"].arrayValue ?? []
    }

    /// the value with its list replaced, every other key kept
    private static func written(_ raw: String, _ list: [JSONValue]) -> String {
        var root = (try? JSONValue.parse(raw))?.object ?? [:]
        var value = root["value"]?.object ?? [:]
        value["workspaces"] = .array(list)
        root["value"] = .object(value)
        return JSONValue.object(root).serialized()
    }
}
