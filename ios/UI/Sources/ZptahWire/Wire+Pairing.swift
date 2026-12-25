import Foundation
import ZptahUI

/// `device.selection`: what this phone sees of the computer (web/protocol/src/methods.ts).
extension Wire {
    /// `workspace` gives the folder of a shared project. An older computer lists no `available`: then only what is
    /// shared can be shown, from the workspace.
    public static func selection(_ json: [String: Any], workspace: [String: Any]) -> PhoneSelection {
        let listed = workspace["projects"] as? [[String: Any]] ?? []
        let paths = Dictionary(listed.compactMap { project in (project["id"] as? String).flatMap { id in (project["path"] as? String).map { (id, $0) } } }, uniquingKeysWith: { first, _ in first })
        let available = json["available"] as? [String: Any]

        func items(_ key: String, notes: [String: String]) -> [PhoneSelection.Item] {
            if let available {
                return (available[key] as? [[String: Any]] ?? []).compactMap { item in
                    let shared = item["shared"] as? Bool == true
                    guard let name = item["name"] as? String, let id = (shared ? item["id"] : nil) as? String ?? item["ref"] as? String else { return nil }
                    // A shared item without an id cannot be named in a change.
                    if shared, item["id"] as? String == nil { return nil }
                    return PhoneSelection.Item(id: id, name: name, note: shared ? notes[id] : nil, shared: shared)
                }
            }
            return (workspace[key] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return PhoneSelection.Item(id: id, name: name, note: notes[id], shared: true)
            }
        }
        return PhoneSelection(projects: items("projects", notes: paths), monos: items("monos", notes: [:]),
                              grantedProjects: json["projects"] as? [String], grantedMonos: json["monos"] as? [String])
    }

    /// The parameters of a change, empty when nothing changed, and whether they add something, which the computer takes
    /// only with a ticket. A group that did not change is left out, and granted ids the computer does not list now stay
    /// granted. Everything, new ones included, is written as null.
    public static func change(_ selection: PhoneSelection) -> (params: [String: Any], widens: Bool) {
        var params: [String: Any] = [:]
        var widens = false
        func group(_ key: String, adding: String, _ items: [PhoneSelection.Item], granted: [String]?, all: Bool) {
            if all, items.allSatisfy({ $0.picked || (granted == nil && !$0.shared) }) {
                guard granted != nil else { return }
                params[key] = NSNull()
                widens = true
                return
            }
            let kept = items.filter { $0.picked && $0.shared }.map(\.id) + (granted ?? []).filter { id in !items.contains { $0.id == id } }
            let added = items.filter { $0.picked && !$0.shared }.map(\.id)
            if let granted, Set(granted) == Set(kept), added.isEmpty { return }
            params[key] = kept
            if !added.isEmpty {
                params[adding] = added
                widens = true
            }
        }
        group("projects", adding: "addProjects", selection.projects, granted: selection.grantedProjects, all: selection.shareNewProjects)
        group("monos", adding: "addMonos", selection.monos, granted: selection.grantedMonos, all: selection.shareNewMonos)
        return (params, widens)
    }
}
