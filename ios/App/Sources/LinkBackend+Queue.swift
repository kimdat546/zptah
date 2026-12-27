import Foundation
import ZptahUI
import ZptahWire

/// The messages waiting to be sent, over the link (capability `messageQueue`).
extension LinkBackend: QueueBackend {
    func change(_ message: MessageQueue.Message, _ change: QueueChange, in chat: ChatStore) async throws -> QueueOutcome {
        var params: [String: Any] = ["conversationId": conversation(chat), "messageId": message.id, "version": message.version]
        let method: String
        switch change {
        case .edit(let text):
            method = "conversation.waitingEdit"
            params["text"] = text
        case .remove: method = "conversation.waitingRemove"
        case .send: method = "conversation.waitingSend"
        }
        let reply: [String: Any]
        do { reply = try await model.request(method, params) } catch { throw Self.refusal(error) }
        guard let outcome = (reply["outcome"] as? String).flatMap(QueueOutcome.init(rawValue:)) else {
            throw BackendError("\(store.computer.name) did not say what it did. Look there.")
        }
        return outcome
    }

    func readQueue(_ chat: ChatStore) async throws {
        guard let link = chats[chat.id]?.link else { throw BackendError("This chat is not connected") }
        let reply: [String: Any]
        do { reply = try await model.request("conversation.read", ["conversationId": conversation(chat)]) } catch { throw Self.refusal(error) }
        // Frames that came before this answer are older than it.
        await withCheckedContinuation { go in link.reader.afterFrames { go.resume() } }
        // Without the key the computer does not know yet, and `null` means nothing waits.
        guard let queue = reply["queue"] else { return }
        link.queue = queue as? [String: Any]
        chat.messageQueue = link.queue.flatMap(Wire.queue)
    }

    private func conversation(_ chat: ChatStore) -> String {
        ChatTarget(kind: chat.ref.kind == .mono ? "mono" : "session", id: chat.ref.id, title: "").conversationId
    }
}
