import Foundation

/// What part 3.6 asks of the computer.
@MainActor
public protocol MonosBackend: Backend {
    /// Why a Mono's browser cannot be turned on or raised from here and where it can; `nil` when it can, after a passkey check.
    var browserElsewhere: String? { get }
    /// Whether the computer resets a conversation for this phone.
    var offersReset: Bool { get }
    /// The sessions a Mono started, as far as the workspace lists them.
    func sessions(of mono: String) -> [SessionSummary]
    func details(of mono: String) async throws -> MonoDetails
    /// The whole text of the soul, the memory or the playbook. Viewing only.
    func file(_ file: MonoFile, of mono: String) async throws -> String
    func run(action: String, of mono: String) async throws
    func board(of mono: String) async throws -> MonoBoard
    func change(_ change: MonoTaskChange, task: String, of mono: String) async throws -> MonoBoard
    func log(of mono: String, kind: String?, outcome: String?, before: Int?) async throws -> MonoLogPage
    /// What a new Mono can be given.
    func newMonoOptions() async throws -> NewMonoOptions
    /// The new Mono, with its name, look, projects and settings saved. Full access is not set here: it is asked of an
    /// existing Mono, with `turnOnFullAccess`. Throws only when no Mono was made.
    func createMono(name: String, look: MonoLook, projects: [String], setup: MonoSetup) async throws -> MadeMono
    func update(_ change: MonoChange, mono: String) async throws
    func browser(of mono: String) async throws -> MonoBrowser
    /// Asks for the passkey when `change` raises something.
    func change(_ change: MonoBrowserChange, browserOf mono: String) async throws -> MonoBrowser
    /// Why a conversation cannot be reset from here and where it can; `nil` when it can, after a passkey check.
    var resetElsewhere: String? { get }
    /// Only reachable when `resetElsewhere` is `nil`.
    func reset(mono: String, deleteFiles: Bool) async throws
    /// After a lost answer: whether the chat has lost what it had before `reset`. Throws when that cannot be told.
    func wasReset(mono: String) async throws -> Bool
    /// Whether the computer deletes a Mono for this phone.
    var offersDelete: Bool { get }
    /// Why a Mono cannot be deleted from here and where it can; `nil` when it can, after a passkey check.
    var deleteElsewhere: String? { get }
    /// Only reachable when `deleteElsewhere` is `nil`. An error means that the Mono is still there, except a lost answer.
    func delete(mono: String) async throws
    /// After a lost answer: whether the Mono is gone. Throws when that cannot be told.
    func isGone(mono: String) async throws -> Bool
    /// Why Full access cannot be turned on from here and where it can; `nil` when it can, after a passkey check.
    var fullAccessElsewhere: String? { get }
    /// Only reachable when `fullAccessElsewhere` is `nil`.
    func turnOnFullAccess(mono: String) async throws
}

extension AppStore {
    var monosBackend: (any MonosBackend)? { backend as? any MonosBackend }
}
