import Foundation
import ZptahUI

/// Messages waiting on the computer: `-screen queue|queueList|queueEdit|queueReadOnly|queueMono`, and
/// `-queueOutcome changed|alreadySent|gone|unavailable` for how the next change ends.
extension SampleBackend {
    func showQueue(_ screen: String) -> Bool {
        guard ["queue", "queueList", "queueEdit", "queueReadOnly", "queueMono"].contains(screen) else { return false }
        let pixel = Samples.pixel
        store.offersQueue = true
        if screen == "queueReadOnly" { store.computer.canControl = false }
        let queue = screen == "queueMono" ? Samples.outbox : Samples.followUps
        sampleQueues[pixel] = queue
        openChat(pixel, opensAtTop: false) { [weak self] chat in
            chat.subtitle = "Working · storefront"
            chat.isWorking = true
            chat.catalog = Samples.catalog(access: "auto")
            chat.items = (1...6).flatMap { n in
                [ChatItem(id: "ask\(n)", .user("Question \(n)")), ChatItem(id: "a\(n)", .text("Answer \(n). " + String(repeating: "Some more words to fill the page. ", count: 4)))]
            } + [ChatItem(id: "last", .text("I am on the second failure now."))]
            chat.messageQueue = self?.sampleQueues[pixel]
            if screen == "queueList" || screen == "queueReadOnly" || screen == "queueMono" { chat.sheet = .queue }
            if screen == "queueEdit", let first = queue.messages.first {
                chat.queueEdit = QueueEdit(messageId: first.id, version: first.version, original: first.text, text: first.text)
                chat.sheet = .queue
            }
        }
        return true
    }
}

extension SampleBackend: QueueBackend {
    public func change(_ message: MessageQueue.Message, _ change: QueueChange, in chat: ChatStore) async throws -> QueueOutcome {
        var outcome = QueueOutcome.done
        try await answered {
            guard var queue = sampleQueues[chat.ref], let at = queue.messages.firstIndex(where: { $0.id == message.id }) else { outcome = .gone; return }
            if !sampleQueueOutcomes.isEmpty { outcome = sampleQueueOutcomes.removeFirst() }
            if outcome == .done, queue.messages[at].version != message.version { outcome = .changed }
            switch outcome {
            case .done:
                if case .edit(let text) = change {
                    queue.messages[at].text = text
                    queue.messages[at].version += "+"
                } else {
                    queue.messages.remove(at: at)
                }
            case .changed:
                queue.messages[at].text = "Changed on the computer: also run the linter"
                queue.messages[at].version += "+"
            case .alreadySent, .gone: queue.messages.remove(at: at)
            case .unavailable: break
            }
            sampleQueues[chat.ref] = queue.isEmpty ? nil : queue
        }
        chat.messageQueue = sampleQueues[chat.ref]
        return outcome
    }

    public func readQueue(_ chat: ChatStore) async throws {
        try readable()
        chat.messageQueue = sampleQueues[chat.ref]
    }
}

extension Samples {
    static let followUps = MessageQueue(messages: [
        .init(id: "q1", version: "1", text: "Also update the changelog", canSend: true),
        .init(id: "q2", version: "1", text: "Then compare it with this screenshot", files: [.init(name: "checkout.png", isPicture: true), .init(name: "error.log", isPicture: false)], mode: "plan", canSend: true),
    ])

    /// A Mono's outbox: only a failed message can be tried again or discarded.
    static let outbox = MessageQueue(paused: true, messages: [
        .init(id: "m1", version: "1", text: "Send me the report when it is ready", failed: true, canEdit: false, canRemove: true, canSend: true),
        .init(id: "m2", version: "1", text: "And the numbers for last week", canEdit: false, canRemove: false, canSend: false),
    ])
}
