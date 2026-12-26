import Foundation
import ZptahUI

extension Wire {
    /// The reply of `vault.list`. An entry carries no value; a field that would be one is not read.
    public static func vaultEntries(_ json: Object) -> [VaultEntry] {
        objects(json["entries"]).compactMap { item in
            guard let id = string(item["id"]), let name = string(item["name"]) else { return nil }
            return VaultEntry(id: id, name: name, origin: string(item["origin"]) ?? "", username: string(item["username"]) ?? "", note: string(item["note"]) ?? "")
        }
    }

    /// `vault.add`: what is empty is left out.
    public static func vaultAddParams(_ draft: VaultDraft) -> Object {
        var params: Object = ["name": trimmed(draft.name), "value": draft.value.reveal()]
        for (key, text) in [("origin", draft.origin), ("username", draft.username), ("note", draft.note)] where !trimmed(text).isEmpty {
            params[key] = trimmed(text)
        }
        return params
    }

    /// `vault.update`: only what changed. An empty field clears it, an empty value is kept. `nil` when there is a new
    /// value or site and no `ticket`, without which the computer does not take them.
    public static func vaultUpdateParams(_ entry: VaultEntry, _ draft: VaultDraft, ticket: String? = nil) -> Object? {
        var params: Object = ["name": entry.id]
        if draft.needsPasskey(over: entry) {
            guard let ticket else { return nil }
            params["ticket"] = ticket
            if !draft.value.isEmpty { params["value"] = draft.value.reveal() }
            if trimmed(draft.origin) != entry.origin { params["origin"] = trimmed(draft.origin) }
        }
        if trimmed(draft.name) != entry.name { params["newName"] = trimmed(draft.name) }
        if trimmed(draft.username) != entry.username { params["username"] = trimmed(draft.username) }
        if trimmed(draft.note) != entry.note { params["note"] = trimmed(draft.note) }
        return params
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
