import Foundation
import Observation

/// The messages the computer holds until the agent can take them (capability `messageQueue`): a session's
/// follow-ups or a Mono's outbox. Which of edit, delete and send now a message offers is the computer's own rule.
public struct MessageQueue: Hashable, Sendable {
    public struct File: Hashable, Sendable {
        public var name: String
        public var isPicture: Bool

        public init(name: String, isPicture: Bool) {
            self.name = name
            self.isPicture = isPicture
        }
    }

    public struct Message: Identifiable, Hashable, Sendable {
        public var id: String
        /// Goes back with every change, so a change never lands on words this phone has not seen.
        public var version: String
        public var text: String
        public var files: [File]
        /// `plan`, `operator` or `orchestrator`.
        public var mode: String?
        public var failed: Bool
        public var sending: Bool
        public var canEdit: Bool
        public var canRemove: Bool
        public var canSend: Bool

        public init(
            id: String, version: String, text: String, files: [File] = [], mode: String? = nil, failed: Bool = false,
            sending: Bool = false, canEdit: Bool = true, canRemove: Bool = true, canSend: Bool = false
        ) {
            self.id = id
            self.version = version
            self.text = text
            self.files = files
            self.mode = mode
            self.failed = failed
            self.sending = sending
            self.canEdit = canEdit
            self.canRemove = canRemove
            self.canSend = canSend
        }

        /// "Plan mode · Not sent"
        var state: String? {
            let parts = [mode.map { "\($0.prefix(1).uppercased())\($0.dropFirst()) mode" }, sending ? "Sending" : nil, failed ? "Not sent" : nil].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// Nothing is sent until the queue is resumed on the computer, or a message is sent now.
    public var paused: Bool
    public var messages: [Message]

    public init(paused: Bool = false, messages: [Message] = []) {
        self.paused = paused
        self.messages = messages
    }

    public var isEmpty: Bool { messages.isEmpty }
}

/// How the computer ended a change. Only `done` changed anything.
public enum QueueOutcome: String, Sendable { case done, changed, alreadySent, gone, unavailable }

public enum QueueChange: Hashable, Sendable {
    case edit(String)
    case remove
    case send
}

/// Words being written over a waiting message. They belong to that one message and are kept until the computer has
/// them or the user drops them.
public struct QueueEdit: Codable, Hashable, Sendable {
    public var messageId: String
    /// The version of the words the user started from.
    public var version: String
    public var original: String
    public var text: String

    public init(messageId: String, version: String, original: String, text: String) {
        self.messageId = messageId
        self.version = version
        self.original = original
        self.text = text
    }
}

@MainActor
public protocol QueueBackend: AnyObject {
    /// Throws when no outcome is known. A lost answer is a `SendRefused` with the code `timeout`.
    func change(_ message: MessageQueue.Message, _ change: QueueChange, in chat: ChatStore) async throws -> QueueOutcome
    /// Reads the conversation again and puts what waits now into `chat`.
    func readQueue(_ chat: ChatStore) async throws
}

extension AppStore {
    public var queueBackend: (any QueueBackend)? { backend as? any QueueBackend }

    /// One change to one waiting message, from the tap to what the user is told. `message` carries the version that
    /// goes with it.
    @discardableResult
    func changeQueued(_ message: MessageQueue.Message, _ change: QueueChange, in chat: ChatStore) -> Task<Void, Never>? {
        guard let queue = queueBackend else { return nil }
        let key = chat.key("queue/\(message.id)")
        let failed = switch change {
        case .edit: "The message was not changed"
        case .remove: "The message was not deleted"
        case .send: "The message was not sent"
        }
        return perform(key, failed: failed, check: { [weak self] in
            // The answer was lost: what waits now says what happened.
            try await queue.readQueue(chat)
            guard let self else { return true }
            let now = chat.messageQueue?.messages.first { $0.id == message.id }
            switch change {
            case .edit(let text):
                guard let now else {
                    explain("No longer waiting", "It may have been saved and sent, or removed. Look in the chat. Your text is kept.", key)
                    return true
                }
                if now.text == text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    saved(text, of: message.id, in: chat)
                    return true
                }
            case .remove:
                guard let now else {
                    explain("No longer waiting", "The answer was lost. It was deleted or sent: look in the chat.", key)
                    return true
                }
                if now.sending { explain(.alreadySent, change, key); return true }
            case .send:
                guard let now else {
                    explain("No longer waiting", "The answer was lost. It was sent or deleted: look in the chat.", key)
                    return true
                }
                if now.sending { toast = "Sent"; return true }
            }
            if now?.version != message.version { explain(.changed, change, key); return true }
            return false
        }) { [weak self] in
            let outcome = try await queue.change(message, change, in: chat)
            guard let self else { return }
            // The computer sends the new list by itself. After `done` only a removed row is taken out here; after
            // anything else the list is asked for, so that what is said and what is shown agree.
            if outcome == .done {
                if case .edit(let text) = change { saved(text, of: message.id, in: chat) }
                if change == .send { toast = "Sent" }
                if change == .remove { chat.messageQueue?.messages.removeAll { $0.id == message.id } }
                return
            }
            // A read that fails changes nothing about the outcome.
            try? await queue.readQueue(chat)
            // The open editor says itself that the message changed, above the words as they are now; a notice would
            // cover them.
            let editorSaysIt = outcome == .changed && chat.sheet == .queue && chat.queueEdit?.messageId == message.id
                && chat.messageQueue?.messages.contains { $0.id == message.id && $0.version != message.version } == true
            if !editorSaysIt { explain(outcome, change, key) }
        }
    }

    /// The computer has `text`. Words typed since stay.
    private func saved(_ text: String, of id: String, in chat: ChatStore) {
        if chat.queueEdit?.messageId == id, chat.queueEdit?.text == text { chat.queueEdit = nil }
    }

    private func explain(_ outcome: QueueOutcome, _ change: QueueChange, _ key: String) {
        let kept = if case .edit = change { " Your text is kept." } else { "" }
        switch outcome {
        case .done: return
        case .changed: explain("The message changed on \(computer.name)", "Nothing was done. Check what it says now, then try again.\(kept)", key)
        case .alreadySent: explain("Already sent", "The agent has this message, so nothing was changed.\(kept)", key)
        case .gone: explain("No longer waiting", "It was removed or sent on \(computer.name). Nothing was changed.\(kept)", key)
        case .unavailable: explain("\(computer.name) can't do that now", "Nothing was changed. Try again later, or do it on \(computer.name).\(kept)", key)
        }
    }

    private func explain(_ title: String, _ message: String, _ key: String) { changes.report(title, message, key: key) }
}
