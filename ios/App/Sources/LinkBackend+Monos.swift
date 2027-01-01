import Foundation
import ZptahUI
import ZptahWire

/// The Mono pages over the real link.
extension LinkBackend: MonosBackend {
    // A passkey needs the Associated Domains entitlement of the paid Apple account. What needs one goes over the server's
    // page, as far as its owner turned that on.
    var browserElsewhere: String? {
        elsewhere(.monoBrowser, "Change it")
            ?? (model.computerTakes("monoBrowserSetup") ? nil : "\(store.computer.name) does not take this from a phone. Change it there.")
    }
    var resetElsewhere: String? { elsewhere(.monoReset, "Reset it") }

    /// Why something that needs a passkey cannot be done from here, and where it can.
    private func elsewhere(_ feature: HandoffFeature, _ doing: String) -> String? {
        let computer = store.computer.name
        if !model.canControl { return "This phone is read only. \(doing) on \(computer)." }
        return model.offers(feature) ? nil : "This needs your passkey, and your server does not take it from this app. \(doing) on \(computer)."
    }
    var fullAccessElsewhere: String? {
        let computer = store.computer.name
        if model.handoff != true { return "This needs your passkey, which this app cannot use here. Turn it on at \(computer)." }
        if !model.canControl { return "This phone is read only. Turn it on at \(computer), or give this phone Control there under Settings, Devices, Web app." }
        let known = model.computerTakes("monoFullAccess")
        return known ? nil : "\(computer) does not take this from a phone. Turn it on there."
    }
    var offersReset: Bool { model.computerTakes("monoReset") }

    func sessions(of mono: String) -> [SessionSummary] {
        guard let text = model.lastWorkspaceJson else { return [] }
        return Wire.monoSessions(JSON.object(text), mono: mono)
    }

    func details(of mono: String) async throws -> MonoDetails {
        var details = Wire.monoDetails(try await ask("mono.profile", ["monoId": mono]), now: Date())
        // A computer that says nothing about why: what the list, filled in by this phone, knows.
        Wire.show(store.mono(mono)?.wait, in: &details, now: Date())
        if let text = model.lastWorkspaceJson {
            let workspace = JSON.object(text)
            let entry = (workspace["monos"] as? [[String: Any]] ?? []).first { $0["id"] as? String == mono }
            details.projectIds = entry?["projectIds"] as? [String] ?? []
            details.subsessionsModel = (entry?["subsessions"] as? [String: Any])?["model"] as? String
        }
        // The task counts and the model are not in the profile; the page stands without them.
        if let board = try? await ask("mono.board", ["monoId": mono]) {
            let board = Wire.board(board)
            details.openTasks = board.open
            details.tasksNeedingYou = board.tasks.filter { $0.lane == .needsYou }.count
        }
        if let models = try? await ask("models.list", ["conversationId": "mono:\(mono)"]) { details.model = Wire.catalog(models)?.current?.name }
        let mine = sessions(of: mono)
        if !mine.isEmpty {
            let working = mine.filter { $0.status == .working }.count
            details.sessionsNote = working > 0 ? "\(working) working, \(mine.count - working) more" : Format.plural(mine.count, "session")
        }
        if let memory = try? await file(.memory, of: mono) {
            let facts = MemoryFact.parse(memory).count
            if facts > 0 { details.factCount = facts }
        }
        return details
    }

    func file(_ file: MonoFile, of mono: String) async throws -> String {
        try await ask("mono.file", ["monoId": mono, "file": file.rawValue])["text"] as? String ?? ""
    }

    func run(action: String, of mono: String) async throws {
        _ = try await ask("mono.runAction", ["monoId": mono, "actionId": action])
    }

    func board(of mono: String) async throws -> MonoBoard {
        Wire.board(try await ask("mono.board", ["monoId": mono]))
    }

    func change(_ change: MonoTaskChange, task: String, of mono: String) async throws -> MonoBoard {
        var params: [String: Any] = ["monoId": mono, "id": task]
        switch change {
        case .done: params["action"] = "done"
        case .reopen: params["action"] = "reopen"
        case .delete: params["action"] = "delete"
        case .priority(let priority):
            params["action"] = "priority"
            params["priority"] = priority.rawValue
        case .note(let body):
            params["action"] = "note"
            params["body"] = body
        }
        return Wire.board(try await ask("mono.boardUpdate", params))
    }

    func log(of mono: String, kind: String?, outcome: String?, before: Int?) async throws -> MonoLogPage {
        var params: [String: Any] = ["monoId": mono, "limit": 50]
        if let kind { params["class"] = kind }
        if let outcome { params["outcome"] = outcome }
        if let before { params["before"] = before }
        return Wire.log(try await ask("mono.actionLog", params), now: Date())
    }

    func newMonoOptions() async throws -> NewMonoOptions {
        guard let options = Wire.newMonoOptions(try await ask("models.list", [:])) else { throw BackendError("\(store.computer.name) sent no models.") }
        return options
    }

    func createMono(name: String, look: MonoLook, projects: [String], setup: MonoSetup) async throws -> MadeMono {
        guard let id = try await ask("mono.create", [:])["monoId"] as? String else { throw BackendError("No Mono was created") }
        // The Mono exists from here on: a failed change is reported, never followed by another Mono.
        var unsaved: [String] = []
        var reason: String?
        func save(_ part: String, _ change: () async throws -> Void) async -> Bool {
            do { try await change(); return true } catch {
                unsaved.append(part)
                reason = reason ?? error.localizedDescription
                return false
            }
        }
        _ = await save("the name, look and projects") {
            var params = Wire.updateParams(.name(name)).merging(Wire.updateParams(.look(look))) { $1 }
            params["monoId"] = id
            if let first = projects.first { params["addProject"] = first }
            _ = try await ask("mono.update", params)
            for project in projects.dropFirst() { try await update(.addProject(project), mono: id) }
        }
        let access = setup.wantsFullAccess ? nil : setup.access
        if setup.model != nil || setup.account != nil || setup.access != nil { await chatOpened(of: id) }
        var modelSaved = true
        if let model = setup.model, let harness = setup.harness {
            modelSaved = await save("the model") {
                var params: [String: Any] = ["model": model, "harness": harness]
                if !setup.settings.isEmpty { params["modelSettings"] = setup.settings }
                try await configure(params, mono: id)
            }
        }
        if let account = setup.account {
            // Not without its model: it may belong to another provider than the one the Mono has.
            if modelSaved {
                _ = await save("the account") { try await configure(["providerAccountId": account, "switchAccount": true], mono: id) }
            } else {
                unsaved.append("the account")
            }
        }
        if let access { _ = await save("the access") { try await configure(["runtimeMode": access], mono: id) } }
        await refresh()
        let message = unsaved.isEmpty ? nil
            : "\(name) was created, but \(unsaved.formatted(.list(type: .and))) \(unsaved.count == 1 ? "was" : "were") not saved: \(reason ?? "") Set it in Edit Mono."
        return MadeMono(chat: ChatRef(.mono, id: id, title: name), unsaved: message)
    }

    /// The computer opens a new Mono's chat on its own time, and takes no setting for it before that. Waits a few
    /// seconds; a chat that still is not there is reported by the change that needs it.
    private func chatOpened(of mono: String) async {
        for attempt in 0..<10 {
            do { _ = try await ask("models.list", ["conversationId": "mono:\(mono)"]); return } catch {
                guard Self.isStillOpening(error), attempt < 9 else { return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func isStillOpening(_ error: Error) -> Bool { error.localizedDescription.contains("still opening") }

    private func configure(_ params: [String: Any], mono: String) async throws {
        var params = params
        params["conversationId"] = "mono:\(mono)"
        _ = try await ask("session.configure", params)
    }

    func update(_ change: MonoChange, mono: String) async throws {
        var params = Wire.updateParams(change)
        params["monoId"] = mono
        _ = try await ask("mono.update", params)
        await refresh()
    }

    func browser(of mono: String) async throws -> MonoBrowser {
        let reply = try await ask("mono.browserSettings", ["monoId": mono])
        let activity = ((try? await ask("mono.profile", ["monoId": mono]))?["browser"] as? [String: Any])?["activity"] as? [[String: Any]]
        guard var browser = Wire.browser(reply, activity: activity ?? []) else { throw BackendError("\(store.computer.name) sent no browser settings") }
        // A computer without the capability refuses the list: it keeps the single choice.
        if !model.computerTakes("monoBrowserProfiles") { browser.allowedProfileIds = nil }
        return browser
    }

    func change(_ change: MonoBrowserChange, browserOf mono: String) async throws -> MonoBrowser {
        // What takes something away needs no passkey. The computer decides that itself too.
        let known = try await browser(of: mono)
        // The list is built from what the computer has now. What was chosen must still make sense on it.
        switch change {
        case .allowProfile where known.allowedProfileIds == nil:
            throw Self.changedMeanwhile(store.computer.name)
        case .removeProfile(let id, let newDefault):
            let rest = (known.allowedProfileIds ?? []).filter { $0 != id }
            guard !rest.isEmpty, id != known.profileId || newDefault.map(rest.contains) == true else { throw Self.changedMeanwhile(store.computer.name) }
        default: break
        }
        var params = Wire.browserParams(change, known)
        params["monoId"] = mono
        if change.raises(known) {
            if let browserElsewhere { throw BackendError(browserElsewhere) }
            guard known.setupAllowed else { throw BackendError("\(store.computer.name) does not take this from a phone. Change it there.") }
            let (action, detail) = Self.handoff(change, known)
            params["ticket"] = try await model.ticket(action, on: desktopId, mono: (mono, name(of: mono)), detail: detail)
            // The page was open for a while: what it named must still be what this change lands on.
            let now: MonoBrowser
            do { now = try await browser(of: mono) } catch is CancellationError { throw CancellationError() } catch {
                throw SendRefused(code: "not_sent", message: "\(store.computer.name) could not be asked again after the passkey. Nothing was changed.")
            }
            guard now.enabled == known.enabled, now.profileId == known.profileId, now.allowedProfileIds == known.allowedProfileIds, now.trust == known.trust,
                  now.blocked == known.blocked, now.allowed == known.allowed else {
                throw Self.changedMeanwhile(store.computer.name)
            }
            // Turned on with the profile that was confirmed, whatever happens until it arrives.
            if case .enabled = change, !known.profileId.isEmpty { params["profileId"] = known.profileId }
        }
        _ = try await ask("mono.browserUpdate", params)
        return try await browser(of: mono)
    }

    private static func changedMeanwhile(_ computer: String) -> SendRefused {
        SendRefused(code: "changed", message: "The browser settings changed on \(computer) meanwhile. Nothing was changed from here: look at them and try again.")
    }

    /// What the server's page confirms for a change that raises something, and the profile or site it is about.
    private static func handoff(_ change: MonoBrowserChange, _ browser: MonoBrowser) -> (HandoffAction, String?) {
        func profile(_ id: String) -> String { browser.profiles.first { $0.id == id }?.name ?? id }
        func level(_ profile: String) -> String { ([browser.trust.label] + (profile.isEmpty ? [] : [profile])).joined(separator: ", ") }
        return switch change {
        case .turnOn(let id): (.browserOn, level(profile(id)))
        case .enabled: (.browserOn, level(browser.profileName))
        case .profile(let id), .allowProfile(let id): (.browserProfile, profile(id))
        // Only the default asks: the page names the one that takes its place.
        case .removeProfile(let id, let newDefault): (.browserProfile, profile(newDefault ?? id))
        case .trust(let trust): (trust == .fullAuto ? .browserFullAuto : .browserAct, nil)
        case .unblock(let site), .block(let site): (.browserUnblock, site)
        case .allow(let site): (.browserAllow, site)
        case .disallow: (.browserAnySite, nil)
        }
    }

    func reset(mono: String, deleteFiles: Bool) async throws {
        if let resetElsewhere { throw BackendError(resetElsewhere) }
        // What the chat had before says afterwards whether it was reset, if the answer is lost.
        beforeReset[mono] = nil
        beforeReset[mono] = try? await turns(of: mono)
        let ticket = try await model.ticket(deleteFiles ? .monoResetFiles : .monoReset, on: desktopId, mono: (mono, name(of: mono)))
        _ = try await ask("mono.reset", ["monoId": mono, "deleteFiles": deleteFiles, "ticket": ticket])
        await refresh()
    }

    func wasReset(mono: String) async throws -> Bool {
        guard let before = beforeReset[mono], !before.isEmpty else { throw BackendError("Look in the chat.") }
        for attempt in 0..<4 {
            if attempt > 0 { try await Task.sleep(for: .seconds(1)) }
            if try await turns(of: mono).isDisjoint(with: before) { return true }
        }
        // The computer stops waiting before a slow reset ends, so an old chat does not say that nothing was done.
        throw BackendError("The chat still looks the same.")
    }

    private func turns(of mono: String) async throws -> Set<String> {
        guard let turns = try await ask("conversation.read", ["conversationId": "mono:\(mono)"])["turns"] as? [[String: Any]] else { throw BackendError("The chat could not be read.") }
        return Set(turns.compactMap { $0["id"] as? String })
    }

    var offersDelete: Bool { model.computerTakes("monoDelete") }
    var deleteElsewhere: String? { elsewhere(.monoDelete, "Delete it") }

    func delete(mono: String) async throws {
        if let deleteElsewhere { throw BackendError(deleteElsewhere) }
        guard offersDelete else { throw BackendError("\(store.computer.name) does not take this from a phone. Delete it there.") }
        let ticket = try await model.ticket(.monoDelete, on: desktopId, mono: (mono, name(of: mono)))
        do {
            _ = try await ask("mono.delete", ["monoId": mono, "ticket": ticket])
        } catch let refused as SendRefused where refused.code != "timeout" {
            // No error proves that the Mono is still there, so the computer is asked first.
            let gone: Bool
            do { gone = try await isGone(mono: mono) } catch {
                throw SendRefused(code: "timeout", message: "The computer did not say whether the Mono is still there.")
            }
            guard gone else { throw refused }
        }
        deletedMonos.insert(mono)
        await refresh()
    }

    func isGone(mono: String) async throws -> Bool {
        do {
            _ = try await ask("mono.profile", ["monoId": mono])
            return false
        } catch let refused as SendRefused where refused.message == "Mono is no longer available" {
            // The same words can mean that its Monos are not loaded. The list tells the two apart.
            let list = Wire.workspace(try await ask("workspace.list", [:]))
            // Without any Mono it says no more than the words did.
            guard !list.monos.isEmpty else { throw BackendError("\(store.computer.name) sent no Monos, so it is not known whether this one is gone.") }
            guard !list.monos.contains(where: { $0.id == mono }) else { return false }
            deletedMonos.insert(mono)
            return true
        }
    }

    /// For the server's page. A Mono just made may not be in the list on screen yet.
    private func name(of mono: String) -> String {
        let listed = store.monos.first { $0.id == mono } ?? model.lastWorkspaceJson.flatMap { Wire.workspace(JSON.object($0)).monos.first { $0.id == mono } }
        return listed?.name ?? "Mono"
    }

    func turnOnFullAccess(mono: String) async throws {
        if let fullAccessElsewhere { throw BackendError(fullAccessElsewhere) }
        let ticket = try await model.ticket(.monoFullAccess, on: desktopId, mono: (mono, name(of: mono)))
        _ = try await ask("session.configure", ["conversationId": "mono:\(mono)", "runtimeMode": "full-access", "confirmFullAccess": true, "ticket": ticket])
        await refresh()
    }

    /// A refusal keeps its code, and reads as the computer's own sentence.
    func ask(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        // The link of another computer is open now: a question about this one must not reach it.
        guard model.currentDesktop?.id == desktopId else { throw CancellationError() }
        do {
            return try await model.request(method, params)
        } catch {
            throw Self.refusal(error)
        }
    }
}
