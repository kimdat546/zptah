import SwiftUI
import ZptahUI

/// States of a chat that no design screen draws, by name.
extension Samples {
    static func text(_ text: String, _ kind: FileContent.Kind) -> FileContent { FileContent(kind: kind, data: Data(text.utf8), size: text.utf8.count) }
}

extension SampleBackend {
    func showChatExtras(_ screen: String) -> Bool {
        let pixel = Samples.pixel
        switch screen {
        case "chatFiles":
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = [
                    ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:40")),
                    ChatItem(id: "text", .text("""
                    I moved the refresh in `src/auth/session.ts:9` and wrote it up in `README.md`.

                    `console.log` and `npm test` are only code.

                    - `data/orders-2023.csv` is the big one
                    - `docs/manual.pdf` has the drawings
                    - `docs/old-notes.md` was moved
                    """)),
                ]
            }
        default: return false
        }
        return true
    }
}
