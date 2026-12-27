import Foundation

/// What part 3.5 asks of the computer.
@MainActor
public protocol ComposerBackend: Backend {
    /// Whether this phone can ask to be allowed to send. Without it the screen only says where to confirm.
    var canRequestControl: Bool { get }
    /// Asks the computer for Control. It changes nothing here: only the computer says when this phone has it.
    /// `again`: one asked before was not answered; the computer is shown a new one.
    func requestControl(again: Bool) async throws
    /// Takes the request back.
    func withdrawControl() async throws
    /// Whether a request of this phone still waits for the computer.
    func controlIsAsked() async throws -> Bool
    /// Whether "Add to folder" is offered among a session's commands.
    var canAddToFolder: Bool { get }
    /// `throws SendRefused` when the computer said no.
    func send(_ message: OutgoingMessage, to chat: ChatStore) async throws
    /// Fills `chat.catalog`.
    func loadCatalog(_ chat: ChatStore) async throws
    /// Fills `chat.usage`.
    func loadUsage(_ chat: ChatStore) async throws
    func configure(_ change: SessionChange, in chat: ChatStore) async throws
    func commands(for chat: ChatStore) async throws -> [SlashItem]
    /// The words the computer answered with, if any.
    func run(_ command: String, enabled: Bool?, text: String?, in chat: ChatStore) async throws -> String?
    /// A new session that starts from a summary of this one.
    func handoff(_ chat: ChatStore) async throws -> ChatRef
    /// `atReset` waits for the limit to reset; `enabled` false cancels that wait.
    func resumeUsage(_ chat: ChatStore, atReset: Bool, enabled: Bool, wake: Bool) async throws
}

extension AppStore {
    var composer: (any ComposerBackend)? { backend as? any ComposerBackend }

    /// Whether this phone can only read and may ask for more.
    var canAskForControl: Bool { composer?.canRequestControl == true && computer.status == .online && !computer.canControl }

    /// What came of the request, for the notices of a phone that can only read.
    var controlWords: String? {
        switch controlAsk {
        case .none: nil
        case .waiting: "Waiting for \(computer.name) to confirm Control."
        case .refused: "\(computer.name) did not give it Control."
        case .denied: "Control was denied on \(computer.name)."
        }
    }

    var controlButton: String {
        switch controlAsk {
        case .none: "Request control"
        case .waiting: "Show request"
        case .refused, .denied: "Ask again"
        }
    }

    /// Asks, or shows the request that waits already.
    func requestControl() {
        if controlAsk == .waiting { showsControlRequest = true } else { askForControl() }
    }

    func askForControl() {
        guard canAskForControl, let composer else { return }
        let again = controlAsk != .none
        perform("control", failed: "Control was not requested", check: { try await composer.controlIsAsked() }, applied: { [weak self] in
            guard let self, !self.computer.canControl else { return }
            self.controlAsk = .waiting
            self.showsControlRequest = true
        }) { try await composer.requestControl(again: again) }
    }

    /// Stays read only. A request that waits is taken back, so that it is not granted later by surprise.
    func keepReadOnly() {
        guard controlAsk == .waiting, let composer else {
            controlAsk = .none
            showsControlRequest = false
            return
        }
        perform("control", failed: "The request was not taken back", check: { try await !composer.controlIsAsked() }, applied: { [weak self] in
            self?.controlAsk = .none
            self?.showsControlRequest = false
        }) { try await composer.withdrawControl() }
    }

    /// Reads whether the request still waits. One that is gone while the phone can still only read was not granted.
    func readControlAsk() async {
        guard canAskForControl, !changes.isRunning("control"), let composer else { return }
        let before = controlAsk
        // A denial stands until this phone asks again, whatever the server still lists.
        if controlDenialStands, before != .waiting { return }
        guard let asked = try? await composer.controlIsAsked(), before == controlAsk, !changes.isRunning("control"), canAskForControl else { return }
        if asked { controlAsk = .waiting } else if before == .waiting { controlAsk = .refused }
    }

    /// What the computer's state says now: its user denied this phone's request for Control. Only a new denial
    /// counts: the one that stood when the phone asked again is not the answer to that request.
    public func controlDenied(_ denied: Bool) {
        defer { controlDenialStands = denied }
        guard denied, !controlDenialStands, !computer.canControl else { return }
        controlAsk = .denied
    }

    /// While the phone can only read: once for a request made earlier, then again and again while one waits.
    func followControlAsk() async {
        while !Task.isCancelled, canAskForControl {
            await readControlAsk()
            guard controlAsk == .waiting else { return }
            try? await Task.sleep(for: controlAskEvery)
        }
    }
}
