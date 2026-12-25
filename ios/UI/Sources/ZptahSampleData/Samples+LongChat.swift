import Foundation
import ZptahUI

/// A long chat as the computer sends it, for the UI tests: the page is on screen first, then the last turns arrive at
/// once, and earlier ones come in pages when asked for.
public struct SampleLongChat {
    /// How long the first turns take.
    public var items = Duration.milliseconds(300)
    /// How long a page of earlier turns takes.
    public var older = Duration.milliseconds(300)
    /// Turns held by the computer, those sent first, and those of one page.
    static let turns = 100, window = 40, page = 20
    public init() {}

    /// Rows of very different heights. Every turn starts with "Question N" and ends with "End of answer N".
    static func turn(_ n: Int) -> [ChatItem] {
        let id = "turn-\(n)"
        let sentence = "The session timeout is shorter than the token refresh, so a slow sign-in ends before the new token arrives. "
        let body: String = switch n % 5 {
        case 0: String(repeating: sentence, count: 14)
        case 1: "Short."
        case 2: "## What changed\n\n" + (1...12).map { "- Step \($0): " + sentence }.joined(separator: "\n") + "\n\n```swift\n" + (1...30).map { "let value\($0) = refresh(after: \($0))" }.joined(separator: "\n") + "\n```"
        case 3: "| File | Lines |\n|---|---|\n" + (1...15).map { "| file\($0).ts | \($0 * 7) |" }.joined(separator: "\n")
        default: (1...8).map { "Paragraph \($0). " + String(repeating: sentence, count: $0 % 3 + 1) }.joined(separator: "\n\n")
        }
        var items = [
            ChatItem(id: "\(id)/ask", .user("Question \(n). " + (n % 4 == 0 ? String(repeating: sentence, count: 9) : "Please look."))),
            ChatItem(id: "\(id)/who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:32")),
            ChatItem(id: "\(id)/work", .work("Worked for 2m 4s · \(n) steps", running: false)),
            ChatItem(id: "\(id)/text", .text(body)),
        ]
        if n % 3 == 0 { items.append(ChatItem(id: "\(id)/files", .files((1...6).map { FileNote(name: "part\($0).ts", note: "Changed") }))) }
        items.append(ChatItem(id: "\(id)/end", .text("End of answer \(n).")))
        return items
    }

    static func turns(_ range: ClosedRange<Int>) -> [ChatItem] { range.flatMap(turn) }
}

extension SampleBackend {
    func openLong(_ chat: ChatStore, _ long: SampleLongChat) {
        chat.subtitle = "Online"
        Task {
            try? await Task.sleep(for: long.items)
            chat.hasOlder = true
            chat.items = SampleLongChat.turns(SampleLongChat.turns - SampleLongChat.window + 1...SampleLongChat.turns)
        }
    }

    func loadOlderLong(_ chat: ChatStore, _ long: SampleLongChat) async {
        sampleOlderAsked += 1
        try? await Task.sleep(for: long.older)
        guard let first = chat.items.first?.id, let n = Int(first.split(separator: "/")[0].dropFirst(5)), n > 1 else { return }
        let from = max(1, n - SampleLongChat.page)
        chat.hasOlder = from > 1
        chat.items = SampleLongChat.turns(from...n - 1) + chat.items
    }
}
