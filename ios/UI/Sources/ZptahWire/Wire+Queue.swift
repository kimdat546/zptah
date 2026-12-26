import Foundation
import ZptahUI

extension Wire {
    /// `queue` of `conversation.read` and of watch frames; `nil` when nothing waits.
    public static func queue(_ json: [String: Any]) -> MessageQueue? {
        let messages = (json["items"] as? [[String: Any]] ?? []).compactMap { item -> MessageQueue.Message? in
            guard let id = item["id"] as? String, let version = item["version"] as? String else { return nil }
            let files = (item["attachments"] as? [[String: Any]] ?? []).compactMap { file -> MessageQueue.File? in
                guard let name = file["name"] as? String else { return nil }
                return .init(name: name, isPicture: file["kind"] as? String == "image")
            }
            let flag = { (key: String) in item[key] as? Bool == true }
            return .init(
                id: id, version: version, text: item["text"] as? String ?? "", files: files, mode: item["mode"] as? String,
                failed: flag("failed"), sending: flag("sending"),
                canEdit: flag("canEdit"), canRemove: flag("canRemove"), canSend: flag("canSend")
            )
        }
        return messages.isEmpty ? nil : MessageQueue(paused: json["paused"] as? Bool == true, messages: messages)
    }
}
