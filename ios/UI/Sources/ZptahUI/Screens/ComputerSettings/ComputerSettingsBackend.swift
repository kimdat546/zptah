import Foundation

/// What the computer settings pages ask for. Only what the desktop lets a remote device see or change.
@MainActor public protocol ComputerSettingsBackend: Backend {
    /// Tells one computer's choices on this phone from another's.
    var computerKey: String { get }
    /// Revoking a device or the computer needs a passkey check, which the released app cannot make yet.
    var canUsePasskeyForDevices: Bool { get }
    /// Whether a waiting device can be confirmed from here, after a passkey check.
    var canConfirmDevices: Bool { get }

    func computerSummary() async -> ComputerSummary
    func devices() async throws -> DeviceList
    func confirm(device: DeviceAccess) async throws
    /// After a lost answer: whether the computer let the device in. Throws when that cannot be told yet.
    func wasConfirmed(device: DeviceAccess) async throws -> Bool
    func deny(device: DeviceAccess) async throws
    func revoke(device: DeviceAccess) async throws
    /// Takes Control from this phone. Only the computer can give it back.
    func lowerToReadOnly() async throws
    /// `refresh` asks the providers again; it needs Control.
    func usageAccounts(refresh: Bool) async throws -> [UsageAccount]
    func updateStatus() async throws -> UpdateStatus
    func update(confirmed: Bool) async throws -> UpdateAnswer
    func reconnect()
    /// The computer forgets this phone.
    func forgetComputer() async throws
    /// Takes the computer out of the account.
    func revokeComputer() async throws
    func diagnostics() async -> BugReport.Diagnostics
    /// `nil` where the phone is not shown them.
    func integrations() async throws -> Integrations?
}

extension AppStore {
    public var computerSettingsBackend: (any ComputerSettingsBackend)? { backend as? any ComputerSettingsBackend }

    /// One change at a time; a second tap while it runs does nothing.
    @discardableResult
    func computerChange(_ done: String? = nil, doing: String? = nil, check: ((any ComputerSettingsBackend) async throws -> Bool)? = nil,
                        _ action: @escaping (any ComputerSettingsBackend) async throws -> Void) -> Task<Void, Never>? {
        let state = computerSettings
        guard !state.busy, !changes.isRunning("computer"), let backend = computerSettingsBackend else { return nil }
        state.busy = true
        return perform("computer", doing: doing, done: done, failed: "\(computer.name) did not do it", check: check.map { check in { try await check(backend) } },
                       applied: { state.revision += 1 }, finished: { _ in state.busy = false; state.sheet = nil }) {
            // Also when it is tried again from the notice.
            state.busy = true
            try await action(backend)
        }
    }
}
