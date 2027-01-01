import Foundation

// What the data is with a choice laid over it. The pages show this while the computer has not answered, and "does the
// computer have it" is the same question: laying the choice over what it has changes nothing.

extension ModelCatalog {
    public func applying(_ change: SessionChange) -> ModelCatalog {
        var next = self
        switch change {
        case .model(let id, let harness):
            next.model = id
            next.harness = harness
        case .setting(let key, let value): next.settings[key] = value
        case .access(let mode): next.access = mode
        case .account(let id): next.account = id
        case .compactWindow: break
        }
        return next
    }

    func has(_ change: SessionChange) -> Bool { applying(change) == self }
}

extension SessionChange {
    /// Changes with the same name wait for each other: model, account and settings go to the computer as one set.
    var field: String {
        switch self {
        case .model, .setting, .account: "runs"
        case .access: "access"
        case .compactWindow: "window"
        }
    }

    var failed: String {
        switch self {
        case .model: "The model was not changed"
        case .setting: "The setting was not changed"
        case .access: "The access was not changed"
        case .account: "The account was not changed"
        case .compactWindow: "Auto-compact was not changed"
        }
    }
}

extension MonoDetails {
    func applying(_ change: MonoChange) -> MonoDetails {
        var next = self
        switch change {
        case .name, .look: break
        case .heartbeat(let minutes): next.heartbeatMinutes = minutes
        case .acceptsPeerMessages(let on): next.acceptsPeerMessages = on
        case .subsessions(_, let model): next.subsessionsModel = model
        case .subsessionsInherit: next.subsessionsModel = nil
        case .addProject(let id): if !next.projectIds.contains(id) { next.projectIds.append(id) }
        case .removeProject(let id): next.projectIds.removeAll { $0 == id }
        }
        return next
    }
}

extension MonoSummary {
    func applying(_ change: MonoChange) -> MonoSummary {
        var next = self
        switch change {
        case .name(let name): next.name = name
        case .look(let look): next.look = look
        default: break
        }
        return next
    }
}

extension MonoChange {
    var field: String {
        switch self {
        case .name, .look: "name"
        case .heartbeat: "heartbeat"
        case .acceptsPeerMessages: "peers"
        case .subsessions, .subsessionsInherit: "subsessions"
        case .addProject(let id), .removeProject(let id): "project/\(id)"
        }
    }
}

extension MonoBrowser {
    public func applying(_ change: MonoBrowserChange) -> MonoBrowser {
        var next = self
        switch change {
        case .enabled(let on): next.enabled = on
        case .profile(let id), .turnOn(let id):
            if case .turnOn = change { next.enabled = true }
            next.profileId = id
            next.profileName = profiles.first { $0.id == id }?.name ?? profileName
            // The default leads the list.
            if let allowed = allowedProfileIds { next.allowedProfileIds = [id] + allowed.filter { $0 != id } }
        case .allowProfile(let id):
            guard var allowed = allowedProfileIds, !allowed.contains(id) else { break }
            allowed.append(id)
            next.allowedProfileIds = allowed
            if profileId.isEmpty {
                next.profileId = id
                next.profileName = profileName(of: id)
            }
        case .removeProfile(let id, let newDefault):
            guard var allowed = allowedProfileIds else { break }
            allowed.removeAll { $0 == id }
            if id == profileId, let newDefault {
                next.profileId = newDefault
                next.profileName = profileName(of: newDefault)
                allowed = [newDefault] + allowed.filter { $0 != newDefault }
            }
            next.allowedProfileIds = allowed
        case .trust(let trust): next.trust = trust
        case .block(let site): if !Self.holds(blocked, site) { next.blocked.append(site) }
        case .unblock(let site): next.blocked.removeAll { $0 == site }
        case .allow(let site): if !Self.holds(allowed, site) { next.allowed.append(site) }
        case .disallow(let site): next.allowed.removeAll { $0 == site }
        }
        return next
    }

    /// The computer writes a site as its full address, whatever was typed.
    private static func holds(_ sites: [String], _ site: String) -> Bool {
        sites.contains { $0 == site || $0.lowercased().hasSuffix("//" + site.lowercased()) }
    }

    func has(_ change: MonoBrowserChange) -> Bool {
        // The computer may keep the list in another order.
        var wanted = applying(change), now = self
        wanted.allowedProfileIds?.sort()
        now.allowedProfileIds?.sort()
        return wanted == now
    }
}

extension MonoBoard {
    /// Whether the board shows that `change` was made to `task`; `nil` when a board cannot show it.
    func has(_ change: MonoTaskChange, task id: String) -> Bool? {
        let task = tasks.first { $0.id == id }
        return switch change {
        case .done: task == nil || task?.lane == .closed
        case .reopen: task.map { $0.lane != .closed } ?? false
        case .delete: task == nil
        case .priority(let priority): task?.priority == priority
        case .note: nil
        }
    }
}

extension ChiefProfile {
    func applying(_ change: ChiefChange) -> ChiefProfile {
        var next = self
        switch change {
        case .name(let name): next.name = name
        case .look(let look): next.look = look
        case .model(let model): next.model = model
        case .tellsWhenDelivered(let on): next.tellsWhenDelivered = on
        }
        return next
    }
}

extension ChiefChange {
    var field: String {
        switch self {
        case .name, .look: "name"
        case .model: "model"
        case .tellsWhenDelivered: "delivered"
        }
    }
}
