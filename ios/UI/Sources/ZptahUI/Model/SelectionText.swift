import Foundation

/// What "Add to chat" puts into the message box, in the desktop's words: `append_selection_quote` of
/// crates/monocode-core/src/composer.rs, and `format_reference` of crates/zptah-widgets/src/file_editor/selection.rs.
enum SelectionText {
    /// The words of an answer as a quote after `draft`. `draft` itself when nothing but space was selected.
    static func quote(_ words: String, after draft: String) -> String {
        let words = trimmed(words.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        guard !words.isEmpty else { return draft }
        return paragraph(words.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n"), after: draft)
    }

    /// `text` as its own paragraph after `draft`, with the cursor's place under it.
    static func paragraph(_ text: String, after draft: String) -> String {
        let gap = draft.isEmpty || draft.hasSuffix("\n\n") ? "" : draft.hasSuffix("\n") ? "\n" : "\n\n"
        return draft + gap + text + "\n\n"
    }

    /// Lines of a file, named and not copied: the agent reads them itself. `@src/a.ts (lines 2-4)`
    static func reference(_ path: String, lines: ClosedRange<Int>) -> String {
        let path = path.replacingOccurrences(of: "\\", with: "/")
        // By scalar: a CRLF pair is one character to Swift.
        let safe = String(String.UnicodeScalarView(path.unicodeScalars.map { ["`", "\r", "\n"].contains($0) ? "'" : $0 }))
        let name = isMentionable(path) ? "@\(path)" : "`\(safe)`"
        return lines.count == 1 ? "\(name) (line \(lines.lowerBound))" : "\(name) (lines \(lines.lowerBound)-\(lines.upperBound))"
    }

    /// Whether the computer reads `@path` as this file.
    private static func isMentionable(_ path: String) -> Bool {
        !path.isEmpty && path.utf16.count <= 120
            && !path.unicodeScalars.contains { $0.properties.isWhitespace || $0 == "\u{FEFF}" || $0 == "@" || $0.properties.generalCategory == .control }
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
