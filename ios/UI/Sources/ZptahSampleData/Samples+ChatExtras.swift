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
        case "wideCode":
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = (1...6).map { ChatItem(id: "before-\($0)", .text("Step \($0) of the fix is done and checked.")) } + [
                    ChatItem(id: "code", .text("""
                    ```swift
                    let first = refresh(after: .seconds(60), before: session.expires, retrying: 3, reason: "the token ran out")
                    ```
                    """)),
                ] + (1...20).map { ChatItem(id: "after-\($0)", .text("Note \($0) on what is left.")) }
            }
        case "turnWork":
            let step = { (id: String, kind: WorkStepRow.Kind, label: String, failed: Bool) in WorkStepRow(id: id, kind: kind, label: label, failed: failed) }
            let detail = ActivityDetail(subtitle: "Turn of 9:32 · 3 steps", headline: "Worked for 2m 4s", steps: [step("1", .read, "Read 3 files", false)], entries: [
                .note(id: "a", text: "I will look at how the session is kept first."),
                .phase(step("1", .read, "Read 3 files", false), calls: [step("1a", .read, "Read session.ts", false), step("1b", .read, "Read token.ts", false), step("1c", .read, "Read login.spec.ts", false)]),
                .note(id: "b", text: "The refresh runs **after** the session ends. I will move it earlier in `session.ts`."),
                .phase(step("2", .edit, "Edited session.ts", false), calls: [step("2a", .edit, "Edited session.ts", false)]),
                .phase(step("3", .run, "Ran the tests", true), calls: [step("3a", .run, "npm test -- login", true), step("3b", .run, "npm test", false)]),
            ], metrics: Samples.metrics)
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = [
                    ChatItem(id: "ask", .user("Fix the login test")),
                    ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:32")),
                    ChatItem(id: "work", .work("Worked for 2m 4s · 6 steps", running: false, detail: detail)),
                    ChatItem(id: "text", .text("The test passes now.")),
                ]
            }
        case "controlAsk", "controlGranted", "controlRefused":
            store.computer.canControl = false
            store.controlRequest = .init(fingerprint: "9c41e07d52ba")
            store.controlAskEvery = .seconds(1)
            sampleControl = screen == "controlAsk" ? nil : (screen == "controlGranted", 5)
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = [
                    ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:40")),
                    ChatItem(id: "text", .text("The notes are ready. Shall I publish them?")),
                ]
            }
        case "selection":
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = [
                    ChatItem(id: "ask", .user("What did you change?")),
                    ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:40")),
                    ChatItem(id: "text", .text("""
                    ## Heading

                    Phiên **đăng nhập** 🎉 lasts longer now, see `README.md`.

                    - Listed

                    > Quoted

                    | Column | Lines |
                    |---|---|
                    | Celled | 12 |

                    ```swift
                    let first = 1
                    let second = 2
                    ```
                    """)),
                    ChatItem(id: "long", .text("| Long | B | C |\n|---|---|---|\n" + (1...15).map { "| Row\($0) | b | c |" }.joined(separator: "\n"))),
                ]
            }
        case "ownMessages":
            openChat(pixel) { chat in
                chat.subtitle = "Online · storefront"
                chat.items = [
                    ChatItem(id: "one", .user("Is the release ready?")),
                    ChatItem(id: "two", .user("Check the notes too"), own: .init(time: "9:40", reaction: "👀")),
                    ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:41")),
                    ChatItem(id: "text", .text("Both are ready.")),
                    ChatItem(id: "relay", .user("Publish the notes at noon"), own: .init(time: "9:50", via: "Chief")),
                ]
            }
        case "monoChanges":
            openChat(pixel) { chat in
                chat.items = [ChatItem(id: "changes", .changes([ChangeRow(kind: .changes, note: "fix/login-timeout", stat: "+43 −4"), ChangeRow(kind: .pullRequest, note: "Not created yet")]))]
            }
        default: return false
        }
        return true
    }
}
