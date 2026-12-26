import Foundation
import ZptahUI

/// A long chat as the computer sends it, for the UI tests: the page is on screen first, then the last turns arrive at
/// once, and earlier ones come in pages when asked for.
public struct SampleLongChat {
    /// How long the first turns take.
    public var items = Duration.milliseconds(300)
    /// How long a page of earlier turns takes.
    public var older = Duration.milliseconds(300)
    /// What else happens while it opens: "live" (an answer still being written), "twice" (a few turns first, then all),
    /// "ids" (all rows replaced), "tall" (rows of many screens), "short" (two turns that fit the screen), "picture"
    /// (a chart is last), "photos" (many messages have pictures, which the computer sends one after another).
    public var kind = ""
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

    func shaped(_ items: [ChatItem]) -> [ChatItem] {
        if kind == "photos" {
            return items.map { item in
                guard case .user = item.content, let n = Int(item.id.dropFirst(5).prefix { $0.isNumber }), n % 2 == 1 || n == Self.turns else { return item }
                let files = (0...n % 3).map { ListedFiles.File(name: "photo\(n)-\($0).png", isPicture: true) }
                return ChatItem(id: item.id, item.content, own: .init(at: Date(timeIntervalSince1970: Double(n)), files: files.count, listed: .init(turnId: "t\(n)", itemId: "r\(n)", files: files)))
            }
        }
        guard kind == "tall" else { return items }
        return items.enumerated().map { index, item in
            guard index % 9 == 4, case .text(let text) = item.content else { return item }
            return ChatItem(id: item.id, .text(String(repeating: text + "\n\n", count: 12)))
        }
    }

    static func turns(_ range: ClosedRange<Int>) -> [ChatItem] { range.flatMap(turn) }
}

extension SampleBackend {
    func openLong(_ chat: ChatStore, _ long: SampleLongChat) {
        chat.subtitle = "Online"
        store.sendsPictures = long.kind == "photos"
        samplePicturesTake = .milliseconds(700)
        let total = SampleLongChat.turns
        let window = long.shaped(SampleLongChat.turns(total - SampleLongChat.window + 1...total))
        if long.kind == "short" || long.kind == "picture" {
            let last = long.kind == "short" ? SampleLongChat.turn(1) + SampleLongChat.turn(11) : window + [ChatItem(id: "picture", .visual(Samples.signups))]
            Task {
                try? await Task.sleep(for: long.items)
                chat.afterSlide { chat.items = last }
            }
            return
        }
        Task {
            try? await Task.sleep(for: long.items)
            await withCheckedContinuation { go in chat.afterSlide { go.resume() } }
            chat.hasOlder = true
            if long.kind == "twice" || long.kind == "ids" {
                chat.items = long.kind == "twice" ? Array(window.suffix(14)) : window.map { ChatItem(id: "first/" + $0.id, $0.content) }
                try? await Task.sleep(for: .milliseconds(400))
            }
            chat.items = window
            guard long.kind == "live" else { return }
            chat.isWorking = true
            for n in 1...40 {
                try? await Task.sleep(for: .milliseconds(120))
                if n % 8 == 1 { chat.items.append(ChatItem(id: "live-\(n / 8)", .text("Writing."))) }
                guard let last = chat.items.last, case .text(let text) = last.content else { return }
                chat.items[chat.items.count - 1] = ChatItem(id: last.id, .text(text + " More words of answer \(n) arrive while the page opens."))
            }
            chat.isWorking = false
        }
    }

    func loadOlderLong(_ chat: ChatStore, _ long: SampleLongChat, _ ready: () async -> Void) async {
        try? await Task.sleep(for: long.older)
        do { try await reading("older") } catch {
            chat.olderFailed = true
            return
        }
        await ready()
        guard let first = chat.items.first?.id, let n = Int(first.split(separator: "/")[0].dropFirst(5)), n > 1 else { return }
        let from = max(1, n - SampleLongChat.page)
        chat.hasOlder = from > 1
        chat.items = long.shaped(SampleLongChat.turns(from...n - 1)) + chat.items
    }
}
