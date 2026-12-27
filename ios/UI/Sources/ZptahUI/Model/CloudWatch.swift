import Foundation

/// Reading the instances, and what was asked of them until the computer reports it.
extension AppStore {
    /// A Stop or a start was asked, or may have been: it stays a request until a later read says otherwise.
    public func cloudRequested(_ kind: CloudAction.Kind, _ id: String, warning: String? = nil) {
        // Why an earlier stop failed says nothing about what is asked now.
        forgetStopError(id)
        cloud.actions[id] = CloudAction(kind, until: clock().addingTimeInterval(CloudAction.window), warning: warning)
        cloud.revision += 1
    }

    private func forgetStopError(_ id: String) {
        guard let at = cloud.list?.instances.firstIndex(where: { $0.id == id }) else { return }
        cloud.list?.instances[at].stopError = nil
        cloud.list?.instances[at].stopWarning = nil
    }

    /// The computer answered that it is stopped.
    private func cloudStopped(_ id: String) {
        forgetStopError(id)
        cloud.actions[id] = nil
        if let at = cloud.list?.instances.firstIndex(where: { $0.id == id }) {
            cloud.list?.instances[at].state = .stopped
            cloud.list?.instances[at].stopReport = nil
        }
        cloud.revision += 1
    }

    /// Runs a stop or a start and keeps it as asked, also when its answer is lost: it may have been done.
    @discardableResult
    func asked(_ kind: CloudAction.Kind, _ id: String?, _ call: () async throws -> CloudAnswer) async throws -> CloudAnswer {
        do {
            let answer = try await call()
            if let id {
                if answer.stopped { cloudStopped(id) } else { cloudRequested(kind, id, warning: answer.warning) }
            }
            return answer
        } catch let lost as SendRefused where lost.code == "timeout" {
            if let id { cloudRequested(kind, id) }
            throw lost
        }
    }

    /// Says how a Stop was answered. A warning stays until it is closed: the instance may wake again, or work was
    /// interrupted, and a stopped row says neither.
    func tell(_ answer: CloudAnswer) {
        toast = answer.stopped ? "The instance has stopped" : "Stop requested"
        guard let warning = answer.warning else { return }
        changes.report(answer.stopped ? "Stopped, with a warning" : "Stop requested, with a warning", HiddenText.name(warning), key: "cloud")
    }

    /// The same for the instance a chat runs on.
    public func cloudRequested(_ kind: CloudAction.Kind, in chat: ChatStore) {
        guard let id = cloudID(of: chat) else { return }
        cloudRequested(kind, id)
    }

    /// The instance a chat runs on: as its watch names it, else as the list has its session.
    public func cloudID(of chat: ChatStore) -> String? {
        if let cloud = chat.cloud, !cloud.instance.isEmpty { return CloudInstance.id(cloud.kind, cloud.instance) }
        return cloud.list?.instances.first { $0.sessions.contains { $0.id == chat.ref.id } }?.id
    }

    /// `action` is past its time and nothing answered it.
    public func cloudUnknown(_ action: CloudAction) -> Bool { clock() >= action.until }

    /// One read. Reading bills nothing and wakes nothing.
    @discardableResult
    public func readCloud() async -> Bool {
        guard let backend = cloudBackend else { return false }
        let asked = cloud.revision
        do {
            let list = try await backend.cloudInstances()
            guard !Task.isCancelled else { return false }
            cloud.list = list
            cloud.listFailure = nil
            // A read sent before something was asked cannot say that it failed.
            for instance in list.instances { cloud.observe(instance.id, instance.state, stopError: asked == cloud.revision ? instance.stopError ?? instance.stopWarning : nil) }
            cloud.reads += 1
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            cloud.listFailure = error.localizedDescription
            cloud.reads += 1
            return false
        }
    }

    /// Reads until the computer answers from a finished read of its instances, or the limit passes: it answers from a
    /// cache and loads behind, so one answer can be old or empty. `update` is told what is known.
    public func checkBeforeStop(_ update: @escaping @MainActor (StopCheck) -> Void) async {
        update(.checking())
        var failure: String?
        var done = false
        var limit: Task<Void, Never>?
        let reader = Task {
            while !Task.isCancelled {
                if await readCloud() {
                    failure = nil
                    if cloud.list?.loading != true {
                        done = true
                        update(.fresh)
                        limit?.cancel()
                        return
                    }
                } else if !Task.isCancelled {
                    failure = cloud.listFailure
                }
                guard !Task.isCancelled else { return }
                update(.checking(failure: failure))
                try? await Task.sleep(for: cloud.stopRetry)
            }
        }
        // Its own clock: a read that never comes back must not keep Stop off.
        let clock = Task {
            try? await Task.sleep(for: cloud.stopLimit)
            guard !Task.isCancelled, !done else { return }
            reader.cancel()
            update(.unchecked(failure: failure))
        }
        limit = clock
        await withTaskCancellationHandler {
            await clock.value
        } onCancel: {
            reader.cancel()
            clock.cancel()
        }
    }

    /// The person asks again about something that is past its time: what the computer says now is shown, whatever it is.
    public func checkCloudAgain(_ id: String) async {
        guard await readCloud() else { return }
        if let action = cloud.actions[id], cloudUnknown(action) { cloud.actions[id] = nil }
        cloud.revision += 1
    }

    /// Archiving a cloud session. The computer answers before it did anything and says only on its own screen when it
    /// refuses, so the session and the instance are read again and nothing is called done before they show it.
    public func archiveCloud(_ session: SessionSummary, stop: Bool) {
        guard canAnswerNow, let backend = sessionsBackend else { toast = cannotChange; return }
        let key = "session/\(session.id)"
        guard changes.begin(key, doing: "Archiving the session") else { return }
        Task {
            defer { changes.end(key) }
            // Which instance it is, read before the session can go from the list. The computer can answer before it
            // has read them all.
            let find = { self.cloud.list?.instances.first { $0.sessions.contains { $0.id == session.id } }?.id }
            var id: String?
            if stop {
                let limit = ContinuousClock.now + cloud.stopLimit
                repeat {
                    let read = await readCloud()
                    id = find()
                    if id != nil || (read && cloud.list?.loading != true) || ContinuousClock.now >= limit { break }
                    try? await Task.sleep(for: cloud.stopRetry)
                } while true
            }
            do {
                try await backend.archive(session, stopInstance: stop)
            } catch let lost as SendRefused where lost.code == "timeout" {
                // It may have arrived: looked at below.
            } catch let refused as SendRefused where refused.code == "instance_busy" {
                let why = stop
                    ? "Another session on this instance is running, waiting or starting, or the instance is being woken or stopped. Nothing was archived. Archive and keep it running, or try again later."
                    : "\(computer.name) is working on this instance. Nothing was archived. Try again when it is done."
                changes.report("The session was not archived", why, key: key)
                return
            } catch {
                report(error, failed: "The session was not archived", key: key)
                return
            }
            toast = "Archive requested"
            if stop, let id { cloudRequested(.stop, id) }
            let end = clock().addingTimeInterval(CloudAction.window)
            var listed: Bool?
            var stopped = !stop
            var stopFailed: String?
            repeat {
                try? await Task.sleep(for: cloud.pollEvery)
                if let read = try? await backend.isListed(session) { listed = read }
                if stop, await readCloud() {
                    id = id ?? find()
                    let now = cloud.list?.instances.first { $0.id == id }
                    if now?.state == .stopped { stopped = true }
                    stopFailed = now?.stopError
                }
            } while !(listed == false && (stopped || stopFailed != nil)) && clock() < end
            switch listed {
            case false?:
                leave(session)
                if stopped {
                    succeeded = stop ? "Archived. The instance has stopped." : "Archived"
                    toast = succeeded
                } else if let stopFailed {
                    changes.report("Archived, but the instance did not stop", "\(HiddenText.name(stopFailed)) It may still bill. Stop it in Cloud.", key: key)
                } else {
                    toast = "Archived. Not known whether the instance stopped. Check Cloud."
                }
            case true?:
                // The computer did not do it: what was asked of the instance with it is over too.
                if stop, let id { cloud.actions[id] = nil }
                toast = "Not archived. See \(computer.name) for why.\(stop ? " The instance may still run." : "")"
            case nil:
                toast = "Not known whether it was archived. Check again."
            }
        }
    }

    /// Reads now, then again for as long as something may change (`useCloudInstances` of the web app): every 7 s for
    /// 150 s after an own action and while an instance moves, more slowly after two minutes, not after ten.
    /// `page` is the list itself; a chat only follows what was asked.
    public func followCloud(page: Bool = true) async {
        let started = clock()
        var failures = 0
        var partial = 0
        cloud.paused = false
        while !Task.isCancelled {
            failures = await readCloud() ? 0 : failures + 1
            guard !Task.isCancelled else { return }
            let pending = cloud.actions.values.contains { !cloudUnknown($0) }
            let loading = page && cloud.list?.loading == true
            let moving = page && cloud.list?.instances.contains(where: \.moving) == true
            guard pending || loading || moving else {
                // A first read that failed is left to the person.
                return
            }
            let elapsed = clock().timeIntervalSince(started)
            if failures >= 3 || (!pending && (elapsed >= 600 || (loading && elapsed >= 60))) { cloud.paused = true; return }
            var wait = cloud.pollEvery
            if loading {
                wait = min(cloud.pollEvery, wait * (1 << min(partial, 3)) / 7)
                partial += 1
            } else if !pending, elapsed >= 120 {
                wait = wait * 30 / 7
            }
            try? await Task.sleep(for: wait)
        }
    }
}
