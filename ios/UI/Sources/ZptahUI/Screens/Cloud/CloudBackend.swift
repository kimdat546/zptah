import Foundation

/// What the cloud pages ask for. Starting, resuming, retrying, keeping and moving can bill: each is one call for one
/// tap, never repeated by the app.
@MainActor public protocol CloudBackend: Backend {
    var canMoveSessions: Bool { get }
    /// No computer can be asked to forget a move it waits to confirm.
    var canWithdrawMove: Bool { get }

    func cloudInstances() async throws -> CloudList
    func stop(instance: CloudInstance) async throws -> CloudAnswer
    func stop(session: String) async throws -> CloudAnswer
    func resume(session: String) async throws
    func retryStart(session: String) async throws
    func keepRunning(session: String) async throws
    func moveToCloud(session: String, kind: String?) async throws
    func cancelMove(session: String) async throws
    func moveToLocal(session: String) async throws
    /// Takes the "confirm on the computer" or "move asked" card off the chat. Nothing is asked of the computer.
    func forgetMove(session: String)
    func cloudSettings() async throws -> CloudSettingsInfo
    func change(_ change: CloudSettingsChange) async throws -> CloudSettingsInfo
    func removalPlan(account: CloudSettingsInfo.Account) async throws -> RemovalPlan
    /// A new plan when what it touches changed meanwhile: nothing was removed then.
    func remove(_ plan: RemovalPlan, deleteSandboxes: Bool) async throws -> RemovalPlan?
}

extension AppStore {
    public var cloudBackend: (any CloudBackend)? { backend as? any CloudBackend }

    /// Whether the computer has a cloud for this phone. Only it can say.
    public enum CloudOffer: Hashable, Sendable { case unknown, offered, notOffered }

    enum CloudGap: Hashable { case offline, waiting, notOffered }
    /// Why there is nothing of the cloud to show; `nil` when its pages can be shown. What was read before stays.
    var cloudGap: CloudGap? {
        if cloudOffer == .notOffered { return .notOffered }
        if cloudOffer == .offered, computer.status == .online || cloud.list != nil { return nil }
        return switch computer.status {
        case .offline, .noRelay: .offline
        default: .waiting
        }
    }

    /// One change at a time; a second tap while it runs does nothing.
    func cloudChange(_ action: @escaping (any CloudBackend) async throws -> Void) {
        let state = cloud
        guard !state.busy, let backend = cloudBackend else { return }
        guard canAnswerNow else { toast = "\(computer.name) cannot be changed from here now"; return }
        guard changes.begin("cloud") else { return }
        state.busy = true
        state.problem = nil
        let asked = state.sheet?.id
        Task {
            defer { state.busy = false; changes.end("cloud") }
            do {
                try await action(backend)
                state.revision += 1
            } catch {
                // Only the sheet that asked; another one opened meanwhile stays.
                if state.sheet?.id == asked { state.sheet = nil }
                // The computer's words for this name its own work only; the phone says what it can be.
                var failure = error
                if (error as? SendRefused)?.code == "instance_busy" { failure = SendRefused(code: "instance_busy", message: "It is being woken or stopped, or \(computer.name) is archiving or converting a session on it. Nothing was done. Try again when that is over.") }
                state.problem = failure.localizedDescription
                // Without "Try again": what is asked here can bill, so it is asked in its own sheet each time.
                report(failure, failed: "\(computer.name) did not do it", key: "cloud")
                // It may have been done all the same: the page reads again.
                state.revision += 1
            }
        }
    }
}
