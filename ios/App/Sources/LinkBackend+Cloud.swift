import Foundation
import ZptahUI
import ZptahWire

/// The cloud over the real link. Each call that can bill is one request for one tap: nothing here retries or repeats
/// it, and a lost answer keeps its command id (`AppModel.request`), so the same decision cannot run twice.
extension LinkBackend: CloudBackend {
    /// The computer lists "cloud" among what it can do. Before its first state nothing is known.
    var cloudOffer: AppStore.CloudOffer {
        guard model.desktopState["capabilities"] != nil else { return store.cloudOffer }
        return has("cloud") ? .offered : .notOffered
    }
    /// Both of the computer's toggles for moves are on, and this phone has Control.
    var canMoveSessions: Bool { store.computer.canControl && has("cloud") && has("cloudMove") }
    /// No method takes back a move the computer waits to confirm.
    var canWithdrawMove: Bool { false }

    private func has(_ capability: String) -> Bool {
        (model.desktopState["capabilities"] as? [String])?.contains(capability) == true
    }

    func cloudInstances() async throws -> CloudList {
        Wire.cloudList(try await ask("cloud.instances", [:]))
    }

    func stop(instance: CloudInstance) async throws -> CloudAnswer {
        try await stopCloud(["kind": instance.kind, "instance": instance.instance])
    }

    func stop(session: String) async throws -> CloudAnswer {
        try await stopCloud(["sessionId": session])
    }

    private func stopCloud(_ params: [String: Any]) async throws -> CloudAnswer {
        let reply = try await ask("cloud.stop", params)
        let warning = reply["warning"] as? String
        guard reply["stopped"] as? Bool == true else { throw BackendError(warning ?? "The computer did not stop it") }
        // `stopped` above only means requested; `state` is what is known, and an older computer sends none.
        return CloudAnswer(warning: warning, stopped: reply["state"] as? String == "stopped")
    }

    func resume(session: String) async throws {
        let reply = try await ask("cloud.resume", ["sessionId": session])
        guard reply["accepted"] as? Bool != false else { throw BackendError("\(store.computer.name) did not start it") }
    }
    func retryStart(session: String) async throws { try await cloud("cloud.retryStart", session) }
    func keepRunning(session: String) async throws { try await cloud("cloud.keepRunning", session) }
    func cancelMove(session: String) async throws {
        try await cloud("cloud.cancelMove", session)
        forgetMove(session: session)
    }

    /// Always a new instance, which is what the sheet says.
    func moveToCloud(session: String, kind: String?) async throws {
        guard let kind else { throw BackendError("Choose where it runs") }
        try await move("cloud.moveToCloud", ["sessionId": session, "target": ["kind": kind, "instance": "new"]], session: session, toCloud: true)
        // An older computer says nothing about a session that is still on it, until it is off.
        hideOldMove(session: session)
        leaving.insert(session)
        showAll(session: session)
    }

    /// Asks for a move. After a lost answer the computer is read once: one that says how a move stands answers
    /// whether it runs. Nothing is asked for a second time here.
    private func move(_ method: String, _ params: [String: Any], session: String, toCloud: Bool) async throws {
        let asked = Date()
        do {
            _ = try await ask(method, params)
        } catch let lost as SendRefused where lost.code == "timeout" {
            let conversation = ChatTarget(kind: "session", id: session, title: "").conversationId
            // No key at all: an older computer, which cannot say.
            guard let read = try? await ask("conversation.read", ["conversationId": conversation]), let field = read["move"] else { throw lost }
            let now = (field as? [String: Any]).flatMap(Wire.moveReport)
            guard let now, now.toCloud == toCloud else { throw lost }
            // An ending from before this try says nothing of it. The two clocks may differ a little.
            guard now.live || now.at.map({ $0 > asked.addingTimeInterval(-120) }) == true else { throw lost }
            model.forgetCommand(method, params)
            for open in chats.values where open.link.target.conversationId == conversation { open.link.move = field as? [String: Any] }
            if now.state == .failed { throw BackendError(now.error.map { "The move failed: \(HiddenText.name($0))" } ?? "The move failed") }
            if now.state == .cancelled { throw BackendError("The move was cancelled") }
        }
    }

    /// An ending of an earlier move says nothing about the one asked now.
    private func hideOldMove(session: String) {
        for open in chats.values where open.store?.ref.id == session && open.store?.moveReport?.live == false { open.store?.hideMove() }
    }

    func forgetMove(session: String) {
        returning.remove(session)
        leaving.remove(session)
        showAll(session: session)
    }

    /// The computer only opens its own confirmation: the chat says so until the session is off the cloud.
    func moveToLocal(session: String) async throws {
        try await move("cloud.moveToLocal", ["sessionId": session], session: session, toCloud: false)
        hideOldMove(session: session)
        returning.insert(session)
        showAll(session: session)
    }

    private func cloud(_ method: String, _ session: String) async throws {
        _ = try await ask(method, ["sessionId": session])
    }

    func cloudSettings() async throws -> CloudSettingsInfo {
        try settings(try await ask("cloudSettings.get", [:]))
    }

    func change(_ change: CloudSettingsChange) async throws -> CloudSettingsInfo {
        try settings(try await ask("cloudSettings.update", Wire.cloudChange(change)))
    }

    func removalPlan(account: CloudSettingsInfo.Account) async throws -> RemovalPlan {
        try plan(try await ask("cloudSettings.removePlan", ["accountId": account.id]))
    }

    func remove(_ plan: RemovalPlan, deleteSandboxes: Bool) async throws -> RemovalPlan? {
        let reply = try await ask("cloudSettings.removeAccount", ["accountId": plan.accountId, "planId": plan.id, "deleteSandboxes": deleteSandboxes])
        switch reply["outcome"] as? String {
        case "done": return nil
        case "changed": return try self.plan(reply["plan"] as? [String: Any] ?? [:])
        default: throw BackendError("The computer sent an answer this app cannot read")
        }
    }

    private func settings(_ reply: [String: Any]) throws -> CloudSettingsInfo {
        guard let info = Wire.cloudSettings(reply) else { throw BackendError("The computer sent an answer this app cannot read") }
        return info
    }

    private func plan(_ reply: [String: Any]) throws -> RemovalPlan {
        let names = Dictionary(store.projectList.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        guard let plan = Wire.removalPlan(reply, names: names) else { throw BackendError("The computer sent an answer this app cannot read") }
        return plan
    }
}
