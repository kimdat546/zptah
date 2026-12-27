import Foundation
import ZptahUI
import ZptahWire

/// The session list's actions over the real link.
extension LinkBackend: SessionsBackend {
    /// The desktop has no list of allowed actions.
    var offersProjectPages: Bool { true }
    var offersCloudMove: Bool { canMoveSessions }
    func changes(of session: SessionSummary) -> String? { nil }
    func allowedActionCount(of session: SessionSummary) -> Int? { nil }
    func hourlyPrice(of session: SessionSummary) -> String? { nil }

    func newSessionOptions(projectId: String) async throws -> NewSessionOptions {
        var options = NewSessionOptions()
        options.catalog = Wire.catalog(try await ask("models.list", ["projectId": projectId]))
        // The session can start without these two, so a computer that does not answer them hides their choices.
        options.worktrees = (try? await ask("project.worktrees", ["projectId": projectId])).map(Wire.worktrees) ?? []
        do {
            options.cloud = Wire.cloudOptions(try await ask("cloud.startOptions", ["projectId": projectId]))
        } catch let refused as SendRefused {
            options.cloudOff = refused.code == "forbidden" || refused.code == "denied"
        } catch {}
        return options
    }

    func start(_ draft: NewSessionDraft) async throws -> ChatRef? {
        let reply: [String: Any]
        do {
            reply = try await ask("session.start", Wire.startParams(draft))
        } catch let refused as SendRefused where refused.code == "instance_busy" {
            throw SendRefused(code: refused.code, message: "That instance is being woken or stopped, or \(store.computer.name) is working on it. Nothing was started. Try again when that is over, or choose a new instance.")
        }
        await refresh()
        return (reply["sessionId"] as? String).map { id in
            let session = store.sessions.first { $0.id == id }
            model.turnStarted(sessionId: id, title: session?.title ?? "Session", project: session.map(\.project))
            return ChatRef(.session, id: id, title: session?.title ?? "Session")
        }
    }

    func rename(_ session: SessionSummary, to title: String) async throws {
        try await change("session.rename", ["conversationId": session.id, "title": title])
    }

    func move(_ session: SessionSummary, to folder: SessionFolder?) async throws {
        try await change("folder.move", ["projectId": session.projectId, "conversationId": session.id, "folderId": folder?.id ?? NSNull()])
    }

    func createFolder(_ name: String, with session: SessionSummary) async throws {
        try await change("folder.create", ["projectId": session.projectId, "conversationIds": [session.id], "name": name])
    }

    func rename(_ folder: SessionFolder, to name: String) async throws {
        try await change("folder.rename", ["projectId": folder.projectId, "folderId": folder.id, "name": name])
    }

    func ungroup(_ folder: SessionFolder) async throws {
        try await change("folder.delete", ["projectId": folder.projectId, "folderId": folder.id])
    }

    func archive(_ session: SessionSummary, stopInstance: Bool?) async throws {
        var params: [String: Any] = ["conversationId": session.id]
        if let stopInstance { params["cloud"] = stopInstance ? "stop" : "keep" }
        try await change("session.archive", params)
        // A cloud archive happens after this answer, or not at all: the row stays until the computer drops it.
        if stopInstance == nil { forget(session) }
    }

    /// Read page by page, since an older session is not in the workspace list. `nil` when it was not found either way.
    func isListed(_ session: SessionSummary) async throws -> Bool? {
        var offset = 0
        for _ in 0..<10 {
            let reply = try await ask("sessions.list", ["projectId": session.projectId, "offset": offset, "limit": 100])
            let cards = reply["sessions"] as? [[String: Any]] ?? []
            if cards.contains(where: { $0["id"] as? String == session.id }) { return true }
            guard reply["hasMore"] as? Bool == true, !cards.isEmpty else {
                forget(session)
                await refresh()
                return false
            }
            offset += cards.count
        }
        return nil
    }

    func delete(_ session: SessionSummary) async throws {
        try await change("session.delete", ["conversationId": session.id])
        forget(session)
    }

    /// How many rows of the page before are read again, to see whether the list moved in between.
    private static let overlap = 5
    private static let pageSize = 30

    func loadOlder(_ project: ProjectSummary) async {
        guard store.olderSessions[project.id]?.loading != true else { return }
        store.olderSessions[project.id, default: OlderSessions()].loading = true
        store.olderSessions[project.id]?.failed = false
        await rereads[project.id]?.value
        let known = store.olderSessions[project.id] ?? OlderSessions()
        let turn = olderTurns[project.id], checks = offersMonoSessions
        do {
            var start = checks ? max(0, known.offset - Self.overlap) : known.offset
            let last = try await page(of: project, from: start, count: known.offset - start + Self.pageSize)
            var found = last.sessions, ids = last.ids, end = start + last.count, first = last.ids.first
            // Sessions left the list since, so this page starts further down than the last one ended: go back to there.
            while checks, start > 0, !(first.map(known.seen.contains) ?? false) {
                let next = max(0, start - Self.pageSize)
                let before = try await page(of: project, from: next, count: start - next + Self.overlap)
                found = before.sessions + found
                ids = before.ids + ids
                end = max(end, next + before.count)
                first = before.ids.first
                start = next
            }
            guard turn == olderTurns[project.id] else { return await loadDropped(project) }
            var page = store.olderSessions[project.id] ?? OlderSessions()
            if known.offset == 0 { page.sessions = [] }
            page.merge(found.filter { !gone.contains($0.id) })
            page.seen.formUnion(ids)
            page.offset = end
            page.hasMore = last.hasMore && last.count > 0
            page.loading = false
            store.olderSessions[project.id] = page
        } catch {
            guard turn == olderTurns[project.id] else { return await loadDropped(project) }
            store.olderSessions[project.id, default: OlderSessions()].failed = true
            store.olderSessions[project.id]?.loading = false
        }
        if rereadDue.remove(project.id) != nil { reread(project) }
    }

    /// The pages were dropped while one was on its way: read from the start, unless that is being done.
    private func loadDropped(_ project: ProjectSummary) async {
        if store.olderSessions[project.id] == nil, project.name == store.sessionFilter.project { await loadOlder(project) }
    }

    func dropOlder(_ id: String) {
        store.olderSessions[id] = nil
        rereadDue.remove(id)
        olderTurns[id, default: 0] += 1
    }

    private func page(of project: ProjectSummary, from start: Int, count: Int) async throws -> (sessions: [SessionSummary], ids: [String], count: Int, hasMore: Bool) {
        var params: [String: Any] = ["projectId": project.id, "offset": start, "limit": min(count, 100)]
        let monos = offersMonoSessions
        if monos { params["includeMonoSessions"] = true }
        let reply = try await ask("sessions.list", params)
        guard reply["sessions"] is [Any] else { throw BackendError("\(store.computer.name) sent no sessions") }
        return Wire.sessionPage(reply, project: project, monos: monos)
    }

    /// The list has only the most recent sessions. One it dropped may still exist: with older pages open its row stays
    /// where it is, and the pages are read again to see.
    func sessionsLeft(_ before: [SessionSummary]) {
        let now = Set(store.allSessions.map(\.id))
        gone.subtract(now)
        guard offersMonoSessions, !store.olderSessions.isEmpty else { return }
        let left = Dictionary(grouping: before.filter { !now.contains($0.id) }, by: \.projectId)
        for (id, sessions) in left where store.olderSessions[id] != nil {
            guard let project = store.projectList.first(where: { $0.id == id }), project.name == store.sessionFilter.project else {
                // Not on screen: read anew when it is.
                dropOlder(id)
                continue
            }
            // Nothing read yet: the first page brings it.
            guard store.olderSessions[id]?.offset ?? 0 > 0 else { continue }
            store.olderSessions[id]?.merge(sessions.filter { !gone.contains($0.id) }.map { session in
                var session = session
                // The list has every session that runs or waits.
                session.status = .idle
                return session
            })
            reread(project)
        }
    }

    /// Reads the pages shown again and puts them in place at once.
    private func reread(_ project: ProjectSummary) {
        guard let known = store.olderSessions[project.id] else { return }
        guard !known.loading, rereads[project.id] == nil else { rereadDue.insert(project.id); return }
        guard known.offset > 0 else { return }
        let turn = olderTurns[project.id]
        rereads[project.id] = Task {
            var found: [SessionSummary] = [], seen: Set<String> = [], start = 0, more = true
            do {
                while more, start < known.offset + Self.pageSize {
                    // Each part begins in the one before, or something left the list between the two reads.
                    let from = max(0, start - Self.overlap)
                    let part = try await page(of: project, from: from, count: 100)
                    if from > 0, !(part.ids.first.map(seen.contains) ?? false) { throw BackendError("The list moved") }
                    found += part.sessions.filter { !seen.contains($0.id) }
                    seen.formUnion(part.ids)
                    more = part.hasMore && from + part.count > start
                    start = max(start, from + part.count)
                }
                if turn == olderTurns[project.id], var page = store.olderSessions[project.id] {
                    page.sessions = found.filter { !gone.contains($0.id) }
                    page.seen = seen
                    page.offset = start
                    page.hasMore = more
                    store.olderSessions[project.id] = page
                }
            } catch {
                // What is shown stays, and is read again with the next list.
                rereads[project.id] = nil
                if store.olderSessions[project.id] != nil { rereadDue.insert(project.id) }
                return
            }
            rereads[project.id] = nil
            if store.olderSessions[project.id]?.loading != true, rereadDue.remove(project.id) != nil { reread(project) }
        }
    }

    /// At each new list.
    func rereadWhatFailed() {
        for id in rereadDue {
            guard rereads[id] == nil, store.olderSessions[id]?.loading == false else { continue }
            rereadDue.remove(id)
            if let project = store.projectList.first(where: { $0.id == id }) { reread(project) }
        }
    }

    private func forget(_ session: SessionSummary) {
        gone.insert(session.id)
        for id in store.olderSessions.keys { store.olderSessions[id]?.sessions.removeAll { $0.id == session.id } }
    }

    private func change(_ method: String, _ params: [String: Any]) async throws {
        _ = try await ask(method, params)
        await refresh()
    }
}
