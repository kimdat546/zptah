import Foundation

/// A Markdown text, read. Reading takes milliseconds for a long answer, so it happens once for each text, and for a chat
/// before its rows are drawn (`prepare`). It is found by the text itself: a message that changed is another text.
public final class MarkdownContent: Sendable {
    let blocks: [MarkdownBlock]
    private let marked: [String: AttributedString]

    init(_ text: String) {
        blocks = MarkdownBlock.parse(text)
        var marked: [String: AttributedString] = [:]
        for block in blocks {
            switch block {
            case .heading(_, let text), .paragraph(let text), .item(_, _, let text), .quote(let text): marked[text] = Self.read(text)
            case .table(let rows): for cell in rows.joined() where marked[cell] == nil { marked[cell] = Self.read(cell) }
            case .code, .rule: break
            }
        }
        self.marked = marked
    }

    /// The words of a block of this text, with their marks. `files`: a tap on a path opens it here; elsewhere it is not
    /// drawn as a link.
    func inline(_ text: String, files: Bool = true) -> AttributedString {
        let words = marked[text] ?? Self.read(text)
        guard !files, words.runs.contains(where: { $0.link.map { !MarkdownLink.isWeb($0) } == true }) else { return words }
        var plain = words
        for run in words.runs { if let link = run.link, !MarkdownLink.isWeb(link) { plain[run.range].link = nil } }
        return plain
    }

    /// Whether `words` are all of one block as it is drawn, or of one cell of a table.
    func shows(_ words: String) -> Bool {
        blocks.contains { block in
            switch block {
            case .heading(_, let text), .paragraph(let text), .item(_, _, let text), .quote(let text): String(inline(text).characters) == words
            case .table(let rows): rows.joined().contains { String(inline($0).characters) == words }
            case .code(_, let code): code == words
            case .rule: false
            }
        }
    }

    // MARK: Kept texts

    private final class Key: NSObject {
        let text: String
        init(_ text: String) { self.text = text }
        override var hash: Int { text.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.text == text }
    }

    private nonisolated(unsafe) static let kept: NSCache<Key, MarkdownContent> = {
        let cache = NSCache<Key, MarkdownContent>()
        // In bytes of text: several long chats.
        cache.totalCostLimit = 1 << 20
        return cache
    }()

    static func isKept(_ text: String) -> Bool { kept.object(forKey: Key(text)) != nil }

    static func of(_ text: String) -> MarkdownContent {
        let key = Key(text)
        if let known = kept.object(forKey: key) { return known }
        let content = MarkdownContent(text)
        kept.setObject(content, forKey: key, cost: text.utf8.count)
        return content
    }

    /// Reads the messages among `items`, the last ones first. Call it away from the main thread.
    public static func prepare(_ items: some BidirectionalCollection<ChatItem>) {
        for item in items.reversed() { if case .text(let text) = item.content { _ = of(text) } }
    }

    // MARK: Reading

    /// Making one takes longer than using it.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Bold, italics, code and links; a bare web address and a file named in code become links too.
    private static func read(_ text: String) -> AttributedString {
        var result = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        let plain = String(result.characters)
        if plain.contains("://"), let detector {
            for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                guard let url = match.url, let found = Range(match.range, in: plain) else { continue }
                let lower = result.index(result.startIndex, offsetByCharacters: plain.distance(from: plain.startIndex, to: found.lowerBound))
                let upper = result.index(lower, offsetByCharacters: plain.distance(from: found.lowerBound, to: found.upperBound))
                if result[lower..<upper].link == nil { result[lower..<upper].link = url }
            }
        }
        if text.contains("`") {
            for run in result.runs where run.link == nil && run.inlinePresentationIntent?.contains(.code) == true {
                if let path = FileLink.path(inCode: String(result[run.range].characters)) { result[run.range].link = FileLink.url(path) }
            }
        }
        return result
    }
}
