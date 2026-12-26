import Foundation
import ZptahUI
import ZptahWire

/// Part 4.7 on the real link. Only what the desktop lets a remote device do is here. Confirming a device goes over the
/// server's page, as far as its owner turned that on; anything else that needs a passkey check is not offered.
extension LinkBackend: ComputerSettingsBackend {
    var computerKey: String { model.currentDesktop?.id ?? "" }
    var canUsePasskeyForDevices: Bool { false }
    var canConfirmDevices: Bool { model.offers(.deviceConfirm) && model.computerTakes("deviceApproval") }

    /// The computer on screen, so that an answer or a second step never lands on another one.
    func current() throws -> Desktop {
        guard let desktop = model.currentDesktop else { throw BackendError("No computer is open") }
        return desktop
    }

    func still(_ desktop: Desktop) throws {
        guard model.currentDesktop?.id == desktop.id else { throw CancellationError() }
    }

    private func reached() throws {
        guard model.confirmed, model.desktopOnline else { throw BackendError("\(store.computer.name) cannot be reached now") }
    }

    /// Each value is read on its own; one that fails is named, one this computer or account does not have is not.
    func computerSummary() async -> ComputerSummary {
        guard let desktop = model.currentDesktop else { return ComputerSummary() }
        var summary = ComputerSummary(computerId: desktop.id, os: desktop.os.map(Self.system), fingerprint: model.computerFingerprint(desktop.id).map(Self.short))
        func read(_ part: ComputerSummary.Part, _ value: () async throws -> Void) async {
            do { try await value() } catch { if !Self.isUnknown(error) { summary.unread.insert(part) } }
        }
        await read(.devices) {
            let grants = try await account("GET", "/api/desktops/\(Self.segment(desktop.id))/grants")
            summary.devicesToConfirm = (grants["grants"] as? [[String: Any]] ?? []).filter { $0["state"] as? String == "pending" }.count
        }
        await read(.linked) { summary.linkedComputers = try await model.api.peers(desktop.id).count }
        guard model.confirmed, model.desktopOnline, model.currentDesktop?.id == desktop.id else {
            summary.unread.formUnion([.health, .update, .projects])
            return summary
        }
        await read(.update) {
            let status = try await updateStatus()
            if status.available { summary.updateVersion = status.latest }
        }
        await read(.projects) {
            let shared = try await selection()
            if !shared.projects.isEmpty { summary.projectsShared = "\(shared.projects.filter(\.shared).count) of \(shared.projects.count)" }
        }
        if (model.desktopState["capabilities"] as? [String])?.contains("hostHealth") != false {
            await read(.health) {
                let health = try await self.health()
                if let used = health.usedBytes, let total = health.totalBytes, total > 0, health.reasons.contains("memory") {
                    summary.healthNote = "Memory \(Int((used / total * 100).rounded()))%"
                }
            }
        }
        return model.currentDesktop?.id == desktop.id ? summary : ComputerSummary()
    }

    /// An older computer that does not know what it was asked: there is no value to miss.
    private static func isUnknown(_ error: any Error) -> Bool {
        let code: String? = switch error {
        case LinkError.Desktop(_, let code, _): code
        case let refused as SendRefused: refused.code
        default: nil
        }
        return code.map { ["unsupported", "unknown_method", "method_not_found"].contains($0) } ?? false
    }

    func devices() async throws -> DeviceList {
        let desktop = try current()
        let grants = try await account("GET", "/api/desktops/\(Self.segment(desktop.id))/grants")
        let known = (try? await account("GET", "/api/devices"))?["devices"] as? [[String: Any]] ?? []
        try still(desktop)
        let seen = Dictionary(known.compactMap { device in (device["id"] as? String).flatMap { id in Self.date(device["lastSeenAt"]).map { (id, $0) } } }, uniquingKeysWith: { first, _ in first })
        let devices = (grants["grants"] as? [[String: Any]] ?? []).compactMap { grant -> DeviceAccess? in
            guard let id = grant["deviceId"] as? String, let name = grant["deviceName"] as? String, let state = grant["state"] as? String, state != "revoked" else { return nil }
            let own = id == model.prefs.deviceId
            let access: DeviceAccess.Access = state == "pending" ? .waiting : grant["permission"] as? String == "control" ? .control : .read
            return DeviceAccess(id: id, name: own ? "This phone" : name, fingerprint: Self.short(grant["fingerprint"] as? String ?? ""),
                                access: access, form: own ? .phone : .other, current: own, lastUsed: seen[id],
                                requestedRead: access == .control && grant["requestedPermission"] as? String == "read")
        }
        let terminal = (model.desktopState["capabilities"] as? [String])?.contains("terminal") == true
        return DeviceList(devices: devices.sorted { $0.current && !$1.current }, webTerminal: terminal ? true : nil)
    }

    /// The new device gets Read and what this phone sees; the computer decides that and checks the ticket.
    func confirm(device: DeviceAccess) async throws {
        guard canConfirmDevices else { throw BackendError("Confirm it on the computer.") }
        try reached()
        let desktop = try current()
        let ticket = try await model.ticket(.deviceConfirm, on: desktopId, device: device.id)
        try still(desktop)
        _ = try await ask("device.confirm", ["deviceId": device.id, "ticket": ticket])
        // The computer tells the server in its own time, and the list comes from the server.
        _ = try? await wasConfirmed(device: device)
    }

    func wasConfirmed(device: DeviceAccess) async throws -> Bool {
        for attempt in 0..<5 {
            if attempt > 0 { try await Task.sleep(for: .seconds(1)) }
            // Not on the list any more: it was denied or forgotten meanwhile.
            guard let found = try await devices().devices.first(where: { $0.id == device.id }) else { return false }
            if found.access != .waiting { return true }
        }
        throw BackendError("\(store.computer.name) did not say yet whether \(device.name) was confirmed.")
    }

    func revoke(device: DeviceAccess) async throws { throw BackendError("Revoke it on the computer or in the web app.") }

    /// Saying no needs no passkey: the server gives a single-use ticket to a device the computer confirmed, and the
    /// computer checks it.
    func deny(device: DeviceAccess) async throws {
        try reached()
        let desktop = try current()
        guard let own = model.prefs.deviceId else { throw BackendError("This phone is not paired") }
        let answer = try await account("POST", "/api/desktops/\(Self.segment(desktop.id))/grants/\(Self.segment(own))/approve-ticket",
                                       ["targetDeviceId": device.id, "decision": "deny"])
        try still(desktop)
        guard let ticket = answer["ticket"] as? String else { throw BackendError("The server sent no ticket") }
        _ = try await ask("device.deny", ["deviceId": device.id, "ticket": ticket])
    }

    func lowerToReadOnly() async throws { try await withdrawControl() }

    func usageAccounts(refresh: Bool) async throws -> [UsageAccount] {
        try reached()
        // The names of the accounts come with the models of a project; without one they stay "Account".
        var catalog: ModelCatalog?
        if let project = store.projectList.first { catalog = Wire.catalog((try? await ask("models.list", ["projectId": project.id])) ?? [:]) }
        var found: [UsageAccount] = []
        var failure: Error?
        for (provider, title) in [("claude", "Claude"), ("codex", "Codex")] {
            var params: [String: Any] = ["provider": provider]
            if refresh { params["refresh"] = true }
            do {
                let reply = try await ask("accounts.usage", params)
                let accounts = reply["accounts"] as? [String: Any] ?? [:]
                let known = catalog?.accounts.filter { $0.provider == provider } ?? []
                // The order of the computer's own list, then whatever it did not name.
                let ids = known.map(\.id).filter { accounts[$0] != nil } + accounts.keys.filter { id in !known.contains { $0.id == id } }.sorted()
                for id in ids {
                    guard let value = accounts[id] as? [String: Any] else { continue }
                    let meters = (value["meters"] as? [[String: Any]] ?? []).compactMap { meter -> UsageAccount.Meter? in
                        guard let title = meter["title"] as? String, let percent = (meter["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
                        let reset = meter["reset"] as? String ?? ""
                        // Only a limit that is reached says 100%. "reset due" is what the computer sends once the
                        // reset time of its last reading has passed.
                        return .init(title: title, percent: percent >= 100 ? 100 : min(99, Int(percent.rounded())), reset: reset, hasReset: reset == "reset due")
                    }
                    let status = value["status"] as? [String: Any]
                    found.append(UsageAccount(
                        id: id, provider: title, name: known.first { $0.id == id }?.label ?? "Account",
                        inUse: catalog?.account == id, updatedAt: Self.date(value["updatedAt"]), stale: value["stale"] as? Bool == true,
                        problem: status?["detail"] as? String ?? status?["label"] as? String, meters: meters
                    ))
                }
            } catch {
                failure = error
            }
        }
        if found.isEmpty, let failure { throw failure }
        return found
    }

    func updateStatus() async throws -> UpdateStatus {
        try reached()
        let reply = try await ask("desktop.updateStatus", [:])
        guard let current = reply["current"] as? String, let latest = reply["latest"] as? String else { throw BackendError("\(store.computer.name) sent no version") }
        return UpdateStatus(current: current, latest: latest, available: reply["updateAvailable"] as? Bool == true,
                            running: running(reply["runningSessions"]), lastFailure: reply["lastFailure"] as? String, checkError: reply["error"] as? String)
    }

    private func running(_ value: Any?) -> [RunningSession] {
        (value as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let session = store.sessions.first { $0.id == id }
            let age = session.map { "\(max(0, Int(store.clock().timeIntervalSince($0.at) / 60)))m" }
            return RunningSession(id: id, title: Wire.title(item["title"]) ?? "A session", note: session?.subtitle ?? "", age: age ?? "")
        }
    }

    /// `confirm` goes only when the user saw the sessions it interrupts.
    func update(confirmed: Bool) async throws -> UpdateAnswer {
        try reached()
        guard store.computer.canControl else { throw BackendError("Updating needs Control") }
        let reply = try await ask("desktop.update", confirmed ? ["confirm": true] : [:])
        switch reply["status"] as? String {
        case "updating": return .updating
        case "up_to_date": return .upToDate
        case "confirmation_required": return .needsConfirmation(running(reply["runningSessions"]))
        default: throw BackendError(reply["message"] as? String ?? "\(store.computer.name) did not start the update")
        }
    }

    func reconnect() {
        if let desktop = model.currentDesktop { model.switchTo(desktop) }
    }

    /// Only with the computer's answer: there is nothing to forget on the phone alone while the computer still knows it.
    func forgetComputer() async throws {
        let desktop = try current()
        guard model.confirmed, model.desktopOnline else {
            throw BackendError("\(desktop.name) cannot be reached, so it still knows this phone. Try again when it is online.")
        }
        _ = try await ask("device.leave", [:])
        ShareFile.clear()
        model.lostAccess(desktop.id)
        // Or the next launch would open it again by itself, and its chats would keep their marks.
        model.forgetLocal(desktop.id)
        store.marks.forget(store.sessions.map(\.chat) + store.monos.map(\.chat))
        if model.currentDesktop?.id == desktop.id { model.switchTo(nil) }
    }

    func revokeComputer() async throws { throw BackendError("Revoke it in the web app, with your passkey.") }

    func diagnostics() async -> BugReport.Diagnostics {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let desktop = [model.currentDesktop?.appVersion, model.currentDesktop?.os.map(Self.system)].compactMap { $0 }.joined(separator: ", ")
        return .init(app: "zptah for phones \(version)", desktop: desktop.isEmpty ? "unknown" : desktop,
                     link: model.confirmed && model.desktopOnline ? "connected" : "not connected", errors: model.errorLog)
    }

    /// The computer does not send these to a phone yet.
    func integrations() async throws -> Integrations? { nil }

    private static func system(_ os: String) -> String {
        switch os {
        case "macos", "darwin": "macOS"
        case "linux": "Linux"
        case "windows", "win32": "Windows"
        default: os
        }
    }

    /// "3f9a 07c2 e51b"
    private static func short(_ fingerprint: String) -> String {
        let start = Array(fingerprint.prefix(12))
        return stride(from: 0, to: start.count, by: 4).map { String(start[$0..<min($0 + 4, start.count)]) }.joined(separator: " ")
    }
}
