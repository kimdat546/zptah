import Foundation
import ZptahUI
import ZptahWire

/// Attachments, models, commands and limits over the real link.
extension LinkBackend: ComposerBackend {
    var canRequestControl: Bool { model.prefs.deviceId != nil && model.currentDesktop != nil }

    /// The server keeps the request and tells the computer, which asks its user. Until the computer itself says
    /// "control" over the link, `model.canControl` stays false and so does everything here.
    func requestControl(again: Bool) async throws {
        // The computer hides a request its user put away, until another one comes.
        if again { try await ask(permission: "read") }
        try await ask(permission: "control")
    }

    func withdrawControl() async throws { try await ask(permission: "read") }

    func controlIsAsked() async throws -> Bool {
        let desktop = try current()
        let grants = try await account("GET", "/api/desktops/\(Self.segment(desktop.id))/grants")
        try still(desktop)
        guard let own = (grants["grants"] as? [[String: Any]])?.first(where: { $0["deviceId"] as? String == model.prefs.deviceId }) else { return false }
        // Given on the server and not yet said by the computer: still on its way.
        return own["requestedPermission"] as? String == "control" || own["state"] as? String == "confirmed" && own["permission"] as? String == "control"
    }

    private func ask(permission: String) async throws {
        let desktop = try current()
        guard let own = model.prefs.deviceId else { throw BackendError("This phone is not paired") }
        _ = try await account("PUT", "/api/desktops/\(Self.segment(desktop.id))/grants/\(Self.segment(own))", ["requestedPermission": permission])
        try still(desktop)
    }

    var canAddToFolder: Bool { store.computer.canControl && store.computer.status == .online }

    func send(_ message: OutgoingMessage, to chat: ChatStore) async throws {
        var params: [String: Any] = ["text": message.text]
        if !message.attachments.isEmpty {
            params["attachments"] = message.attachments.map { ["name": String($0.name.prefix(255)), "mimeType": $0.mimeType, "data": $0.data.base64EncodedString()] }
        }
        if message.wake { params["wake"] = true }
        _ = try await request("conversation.send", chat, params, sending: message.wake ? { chat.sendingCommandId = $0 } : nil)
        if chat.ref.kind == .session {
            model.turnStarted(sessionId: chat.ref.id, title: chat.ref.title, project: store.sessions.first { $0.id == chat.ref.id }.map(\.project))
        }
    }

    func loadCatalog(_ chat: ChatStore) async throws {
        chat.catalogReads += 1
        let mine = chat.catalogReads
        guard let catalog = Wire.catalog(try await request("models.list", chat)) else { throw BackendError("\(store.computer.name) sent no models") }
        // Something newer is shown already.
        guard mine == chat.catalogReads else { return }
        chat.catalog = catalog
        show(chat)
    }

    func loadUsage(_ chat: ChatStore) async throws {
        guard let catalog = chat.catalog, let provider = catalog.usableAccounts.first?.provider, ["claude", "codex"].contains(provider) else { return }
        chat.usage = Wire.usage(try await request("accounts.usage", nil, ["provider": provider]))
    }

    func configure(_ change: SessionChange, in chat: ChatStore) async throws {
        var params: [String: Any] = [:]
        switch change {
        case .model(let id, let harness): params = ["model": id, "harness": harness]
        case .setting(let key, let value):
            var settings = chat.catalog?.settings ?? [:]
            settings[key] = value
            params = ["modelSettings": settings]
        case .access(let mode):
            // Only the Full access sheet sets it, with a passkey ticket.
            guard mode != "full-access" else { throw BackendError("Full access is set on the computer") }
            params = ["runtimeMode": mode]
        case .account(let id): params = ["providerAccountId": id, "switchAccount": true]
        case .compactWindow(let window): params = ["compactWindow": window]
        }
        let reply = try await request("session.configure", chat, params)
        if case .account = change, chat.ref.kind == .session, let next = reply["sessionId"] as? String, next != chat.ref.id {
            store.open(ChatRef(.session, id: next, title: chat.ref.title))
            return
        }
        if case .compactWindow(let window) = change { chat.context?.compactWindow = window }
        // The computer has it from here on. A read that fails now does not make the change a failed one.
        chat.catalogReads += 1
        chat.catalog = chat.catalog?.applying(change)
        do { try await loadCatalog(chat) } catch { show(chat) }
    }

    func commands(for chat: ChatStore) async throws -> [SlashItem] {
        Wire.commands(try await request("commands.list", chat))
    }

    func run(_ command: String, enabled: Bool?, text: String?, in chat: ChatStore) async throws -> String? {
        var params: [String: Any] = ["command": command]
        if let enabled { params["enabled"] = enabled }
        if let text { params["text"] = text }
        return try await request("commands.run", chat, params)["message"] as? String
    }

    func handoff(_ chat: ChatStore) async throws -> ChatRef {
        guard let id = try await request("sessions.handoff", chat)["sessionId"] as? String else { throw BackendError("No session was started") }
        return ChatRef(.session, id: id, title: chat.ref.title)
    }

    func resumeUsage(_ chat: ChatStore, atReset: Bool, enabled: Bool, wake: Bool) async throws {
        guard let limit = chat.usageLimit else { throw BackendError("The limit is already gone") }
        var params: [String: Any] = ["token": limit.token]
        if atReset { params["enabled"] = enabled }
        if wake { params["wake"] = true }
        _ = try await request(atReset ? "session.resumeUsageAtReset" : "session.resumeUsage", chat, params)
        // Whether it still needs you changed with that.
        if chat.ref.kind == .mono { model.monoReasons.forget(chat.ref.id) }
        await model.refreshWorkspace()
    }

    /// One request, about `chat` when there is one. What the computer refuses keeps its code.
    private func request(_ method: String, _ chat: ChatStore?, _ params: [String: Any] = [:], sending: ((String) -> Void)? = nil) async throws -> [String: Any] {
        var params = params
        if let chat { params["conversationId"] = ChatTarget(kind: chat.ref.kind == .mono ? "mono" : "session", id: chat.ref.id, title: "").conversationId }
        do {
            return try await model.request(method, params, sending: sending)
        } catch {
            throw Self.refusal(error)
        }
    }
}
