import Foundation

/// The words of a Markdown message, for the places that show a short piece of it: a row, a notification, a quote.
/// Marks go; words, underscores in names (`snake_case`, `__init__`) and real asterisks (`2 * 3`, `src/*.rs`) stay. The
/// text may be cut anywhere, as while an answer is being written: a mark that was only opened goes too.
///
/// It reads as much of the text as the preview can need and no more, so a long message costs as little as a short one.
public enum PlainPreview {
    /// More than a row or an alert shows.
    public static let max = 300

    /// As one line, cut to `max` characters.
    public static func line(_ markdown: String, max: Int = max) -> String {
        if isPlain(markdown, within: max) { return markdown }
        return cut(blocks(markdown, max: max).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " "), max)
    }

    /// With its line breaks, without empty lines.
    public static func lines(_ markdown: String, max: Int = max) -> String {
        if isPlain(markdown, within: max) { return markdown }
        let lines = blocks(markdown, max: max).joined(separator: "\n").split(whereSeparator: \.isNewline)
        return cut(lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n"), max)
    }

    private static func cut(_ text: String, _ max: Int) -> String {
        guard let end = text.index(text.startIndex, offsetBy: max, limitedBy: text.endIndex), end < text.endIndex else { return text }
        return text[..<end].trimmingCharacters(in: .whitespaces) + "…"
    }

    /// One short line that nothing has to be done to, as most names are.
    private static func isPlain(_ text: String, within max: Int) -> Bool {
        guard text.utf8.count <= max else { return false }
        var last = UInt8(ascii: " ")
        for (index, byte) in text.utf8.enumerated() {
            switch byte {
            case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "`"), UInt8(ascii: "~"), UInt8(ascii: "["), UInt8(ascii: "#"), UInt8(ascii: ">"),
                 UInt8(ascii: "|"), UInt8(ascii: "\\"), UInt8(ascii: "<"), UInt8(ascii: "="), 0..<32: return false
            case UInt8(ascii: " ") where last == byte: return false
            // A list, or a line of dashes.
            case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "0")...UInt8(ascii: "9"): if index == 0 { return false }
            default: break
            }
            last = byte
        }
        return last != UInt8(ascii: " ") || text.isEmpty
    }

    // MARK: Blocks

    private typealias Scalars = [Unicode.Scalar]

    /// The words of each block, from the first one until there are enough.
    private static func blocks(_ markdown: String, max: Int) -> [String] {
        // Room for marks and for the targets of links. What a longer one leaves open is treated as not written yet.
        let read = Scalars(markdown.unicodeScalars.prefix(max * 4 + 1024))
        let lines = read.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" }.map(trimmed)
        let named = Set(lines.compactMap { definition($0) })
        var out: [String] = []
        var length = 0
        var paragraph = Scalars()
        var fence: Unicode.Scalar?
        var inTable = false

        func add(_ words: String) {
            guard !words.isEmpty else { return }
            out.append(words)
            length += words.count
        }
        func flush(isLast: Bool = false) {
            if !paragraph.isEmpty { add(Inline(paragraph, named: named, isLast: isLast).words()) }
            paragraph = []
        }

        for (index, line) in lines.enumerated() {
            if length > max { break }
            let isLast = index == lines.count - 1
            if let open = fence {
                // Code stays as it is written.
                if line.count >= 3, line.allSatisfy({ $0 == open }) || isLast && line.allSatisfy({ $0 == open }) { fence = nil } else if !(isLast && !line.isEmpty && line.allSatisfy { $0 == open }) { add(string(line)) }
                continue
            }
            if let mark = fenceMark(line) { flush(); inTable = false; fence = mark; continue }
            if line.isEmpty { flush(); inTable = false; continue }
            if isRule(line) { flush(); continue }
            if definition(line) != nil { flush(); continue }

            let separates = index + 1 < lines.count && isTableRule(lines[index + 1])
            if isTableRule(line), inTable || line.first == "|" { continue }
            if separates && line.contains("|") || inTable && line.contains("|") || line.first == "|" && !line.starts(with: ["|", "|"]) {
                flush()
                inTable = true
                add(cells(line).map { Inline($0, named: named, isLast: isLast).words() }.filter { !$0.isEmpty }.joined(separator: " · "))
                continue
            }
            inTable = false

            let (words, isOwn) = withoutLead(line)
            if isOwn { flush() }
            if !paragraph.isEmpty { paragraph.append("\n") }
            paragraph += words
        }
        flush(isLast: true)
        return out
    }

    private static func trimmed(_ line: ArraySlice<Unicode.Scalar>) -> Scalars {
        var line = line
        while let first = line.first, first.properties.isWhitespace { line.removeFirst() }
        while let last = line.last, last.properties.isWhitespace { line.removeLast() }
        return Scalars(line)
    }

    private static func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// "```swift"; not "```code``` in a line".
    private static func fenceMark(_ line: Scalars) -> Unicode.Scalar? {
        guard let first = line.first, first == "`" || first == "~", line.starts(with: [first, first, first]) else { return nil }
        return first == "`" && line.drop(while: { $0 == "`" }).contains("`") ? nil : first
    }

    /// "---", "* * *", the line under a heading, and a mark whose words are not written yet.
    private static func isRule(_ line: Scalars) -> Bool {
        let marks = line.filter { $0 != " " }
        guard let first = marks.first, marks.allSatisfy({ $0 == first }) else { return false }
        switch first {
        case "-", "*", "_", "=": return marks.count >= 3 || line.count == 1 && first != "_" && first != "="
        case "+": return line.count == 1
        case "#": return marks.count <= 6
        case ">": return true
        default: return false
        }
    }

    private static func isTableRule(_ line: Scalars) -> Bool {
        line.contains("-") && line.contains("|") && line.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " }
    }

    /// The cells of a row. A pipe in code or behind a backslash separates nothing.
    private static func cells(_ line: Scalars) -> [Scalars] {
        var cells: [Scalars] = [[]]
        var inCode = false
        for (index, scalar) in line.enumerated() {
            let isEscaped = index > 0 && line[index - 1] == "\\"
            if scalar == "`" { inCode.toggle() }
            if scalar == "|", isEscaped { cells[cells.count - 1].removeLast() }
            if scalar == "|", !isEscaped, !inCode { cells.append([]) } else { cells[cells.count - 1].append(scalar) }
        }
        return cells.map { trimmed($0[...]) }
    }

    /// "[name]: https://…", where a link has its target.
    private static func definition(_ line: Scalars) -> String? {
        guard line.first == "[", let close = line.firstIndex(of: "]"), close > 1, line.count > close + 1, line[close + 1] == ":" else { return nil }
        let target = trimmed(line[(close + 2)...])
        guard string(target).contains("://") || target.first == "/" || target.first == "<" else { return nil }
        return string(line[1..<close]).lowercased()
    }

    /// Without the marks of a quote, a heading or a list. `isOwn`: the line does not go on from the one before.
    private static func withoutLead(_ line: Scalars) -> (words: Scalars, isOwn: Bool) {
        var rest = line[...]
        var isOwn = false
        while let first = rest.first {
            var mark = 0
            if first == ">" {
                rest = trimmed(rest.dropFirst())[...]
                isOwn = true
                continue
            } else if first == "#" {
                mark = rest.prefix { $0 == "#" }.count
                if mark > 6 { break }
            } else if first == "-" || first == "*" || first == "+" {
                mark = 1
            } else if ("0"..."9").contains(first) {
                mark = rest.prefix { ("0"..."9").contains($0) }.count
                guard mark <= 3, let dot = rest.dropFirst(mark).first, dot == "." || dot == ")" else { break }
                mark += 1
            } else { break }
            let after = rest.dropFirst(mark)
            guard let space = after.first, space.properties.isWhitespace else { break }
            isOwn = true
            rest = trimmed(after)[...]
            if first == "#" {
                // "## Title ##"
                let bare = Scalars(rest.reversed().drop { $0 == "#" }.reversed())
                if bare.last?.properties.isWhitespace == true { rest = trimmed(bare[...])[...] }
                break
            }
            // "- [x] Done"
            if first == "-" || first == "*" || first == "+", rest.count > 3, rest.dropFirst(3).first == " ", rest.first == "[", rest.dropFirst(2).first == "]",
               let state = rest.dropFirst().first, " xX".unicodeScalars.contains(state) { rest = trimmed(rest.dropFirst(4))[...] }
        }
        return (Scalars(rest), isOwn)
    }

    // MARK: Inside a block

    /// Emphasis as CommonMark pairs it, with the exceptions a preview needs: see `keeps` and `isName`.
    private struct Inline {
        /// A run of `*`, `_` or `~`. What is left of it unpaired is `count`.
        struct Run {
            let mark: Unicode.Scalar
            let size: Int
            var count: Int
            let opens: Bool, closes: Bool
            let before: Unicode.Scalar?, after: Unicode.Scalar?
            let start: Int
        }
        enum Piece { case words(Scalars), run(Int) }

        let text: Scalars
        let named: Set<String>
        /// What is open at its end may still be closed: the text ends here, or was cut here.
        let isLast: Bool
        let depth: Int
        /// Where the last "]" is: no "[" after it is a link.
        let lastClose: Int
        var pieces: [Piece] = []
        var runs: [Run] = []
        var openers: [Int] = []

        init(_ text: Scalars, named: Set<String>, isLast: Bool, depth: Int = 0) {
            self.text = text
            self.named = named
            self.isLast = isLast
            self.depth = depth
            lastClose = text.lastIndex(of: "]") ?? -1
        }

        mutating func add(_ scalar: Unicode.Scalar) { add([scalar]) }
        mutating func add(_ scalars: Scalars) {
            if case .words(let known)? = pieces.last { pieces[pieces.count - 1] = .words(known + scalars) } else { pieces.append(.words(scalars)) }
        }

        func at(_ index: Int) -> Unicode.Scalar? { text.indices.contains(index) ? text[index] : nil }

        func words() -> String {
            var copy = self
            return PlainPreview.string(copy.read())
        }

        mutating func read() -> Scalars {
            var index = 0
            // Words are taken in stretches: one at a time would copy them again and again.
            while index < text.count {
                let stretch = text[index...].prefix { !Self.isMark($0) }
                if !stretch.isEmpty { add(Scalars(stretch)); index += stretch.count; continue }
                index = mark(at: index)
            }
            var out = Scalars()
            for piece in pieces {
                switch piece {
                case .words(let words): out += words
                case .run(let id): if keeps(runs[id]) { out += Scalars(repeating: runs[id].mark, count: runs[id].count) }
                }
            }
            return out
        }

        static func isMark(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar {
            case "*", "_", "~", "`", "[", "!", "\\", "<", ":": true
            default: false
            }
        }

        /// Reads what starts here; returns where the text goes on.
        mutating func mark(at index: Int) -> Int {
            let scalar = text[index]
            switch scalar {
            case "\\":
                if let next = at(index + 1), next.isASCII, PlainPreview.isPunctuation(next) { add(next); return index + 2 }
            case "`":
                let size = text[index...].prefix { $0 == "`" }.count
                // Not closed: only the mark goes.
                guard let end = closingTicks(size, from: index + size) else { return index + size }
                let code = Scalars(text[(index + size)..<end])
                add(PlainPreview.trimmed(code[...]))
                return end + size
            case "*", "_", "~":
                let size = text[index...].prefix { $0 == scalar }.count
                // A keycap emoji.
                if let next = at(index + size), next.value == 0xFE0F || next.value == 0x20E3 { break }
                if scalar == "~", size < 2 { break }
                emphasis(scalar, size, at: index)
                return index + size
            case "!":
                if at(index + 1) == "[", let next = link(at: index + 1) { return next }
            case "[":
                if let next = link(at: index) { return next }
            case "<":
                let inner = text[(index + 1)...].prefix { $0 != ">" && $0 != " " && $0 != "\n" }
                let address = PlainPreview.string(inner)
                if at(index + 1 + inner.count) == ">", address.contains("://") || address.contains("@") { add(Scalars(inner)); return index + inner.count + 2 }
            case ":":
                // A picture of a Mono, ":emo[happy]" (web/app/src/features/monos/emoji.ts).
                if text[index...].starts(with: ":emo[".unicodeScalars) {
                    let name = text[(index + 5)...].prefix { $0 != "]" && $0 != "\n" }
                    let end = index + 5 + name.count
                    if at(end) == "]" { return end + 1 }
                    if isLast, end == text.count { return end }
                }
            default: break
            }
            add(scalar)
            return index + 1
        }

        func closingTicks(_ size: Int, from start: Int) -> Int? {
            var index = start
            while index < text.count {
                guard text[index] == "`" else { index += 1; continue }
                let found = text[index...].prefix { $0 == "`" }.count
                if found == size { return index }
                index += found
            }
            return nil
        }

        /// The words of "[words](target)", "[words][name]" or a picture; `nil` when it is no link.
        mutating func link(at open: Int) -> Int? {
            // Brackets in brackets in brackets: not something to spend time on.
            guard depth < 4 else { return nil }
            if open > lastClose { return unfinishedLink(at: open) }
            var level = 0, index = open, close: Int?
            while index < text.count {
                switch text[index] {
                case "\\": index += 1
                case "`":
                    let size = text[index...].prefix { $0 == "`" }.count
                    index = (closingTicks(size, from: index + size) ?? index) + size - 1
                case "[": level += 1
                case "]": level -= 1; if level == 0 { close = index }
                default: break
                }
                if close != nil { break }
                index += 1
            }
            guard let close else { return unfinishedLink(at: open) }
            let inside = Scalars(text[(open + 1)..<close])
            var end = close + 1
            if at(end) == "(" {
                var level = 0
                while end < text.count {
                    if text[end] == "\\" { end += 2; continue }
                    if text[end] == "(" { level += 1 } else if text[end] == ")" { level -= 1 }
                    end += 1
                    if level == 0 { break }
                }
                // Not closed: a target still being written, or a bracket before other words.
                if level != 0, !isLast || text[(close + 2)...].contains(where: \.properties.isWhitespace) { return nil }
                end = min(end, text.count)
            } else if at(end) == "[", let last = text[end...].firstIndex(of: "]"), named.contains(PlainPreview.string(last == end + 1 ? inside : Scalars(text[(end + 1)..<last])).lowercased()) {
                end = last + 1
            } else if !named.contains(PlainPreview.string(inside).lowercased()) {
                return nil
            }
            var words = Inline(inside, named: named, isLast: false, depth: depth + 1)
            add(words.read())
            return end
        }

        /// "[The rep" and "![", not written to their end. "list[2" is no link.
        func unfinishedLink(at open: Int) -> Int? {
            guard isLast else { return nil }
            let before = at(open - 1)
            guard let next = at(open + 1) else { return before.map(PlainPreview.isWord) == true ? nil : open + 1 }
            return next == " " || before.map(PlainPreview.isWord) == true ? nil : open + 1
        }

        // MARK: Emphasis

        mutating func emphasis(_ mark: Unicode.Scalar, _ size: Int, at start: Int) {
            let before = at(start - 1), after = at(start + size)
            let spaceBefore = before.map(\.properties.isWhitespace) ?? true, spaceAfter = after.map(\.properties.isWhitespace) ?? true
            let signBefore = before.map(PlainPreview.isPunctuation) ?? false, signAfter = after.map(PlainPreview.isPunctuation) ?? false
            let left = !spaceAfter && (!signAfter || spaceBefore || signBefore)
            let right = !spaceBefore && (!signBefore || spaceAfter || signAfter)
            var run = Run(mark: mark, size: size, count: size, opens: mark == "_" ? left && (!right || signBefore) : left,
                          closes: mark == "_" ? right && (!left || signAfter) : right, before: before, after: after, start: start)
            if run.closes {
                while run.count > 0, let place = openers.lastIndex(where: { pairs(runs[$0], run) }) {
                    let used = mark == "~" ? min(run.count, runs[openers[place]].count) : runs[openers[place]].count >= 2 && run.count >= 2 ? 2 : 1
                    run.count -= used
                    runs[openers[place]].count -= used
                    openers.removeSubrange((runs[openers[place]].count == 0 ? place : place + 1)...)
                }
            }
            runs.append(run)
            pieces.append(.run(runs.count - 1))
            if run.opens, run.count > 0 { openers.append(runs.count - 1) }
        }

        func pairs(_ open: Run, _ close: Run) -> Bool {
            guard open.mark == close.mark else { return false }
            if open.opens && open.closes || close.opens && close.closes, (open.size + close.size) % 3 == 0, open.size % 3 != 0 || close.size % 3 != 0 { return false }
            if open.mark == "*" {
                // "2*3*4", "2**3**4"
                let isMath = { (run: Run) in [run.before, run.after].allSatisfy { $0.map { run.size == 1 ? PlainPreview.isASCIIWord($0) : ("0"..."9").contains($0) } ?? false } }
                if isMath(open) || isMath(close) { return false }
                // "src/*.rs and lib/*.rs"
                if open.size == 1, close.size == 1, open.before == "/" || close.before == "/" && close.after == "." { return false }
                // "**Rep*" is written to its first closing mark; elsewhere two do not pair with one.
                if open.size + close.size == 3, !isLast || close.start + close.size < text.count { return false }
                // "**/*.swift and src/**"
                if open.after == "/", close.before == "/" { return false }
            }
            // "__dirname and MAX_", "foo._bar_"
            if open.mark == "_", open.size != close.size || open.before == "." || open.before == "/" { return false }
            return !(open.mark == "_" && open.size == 2 && close.size == 2 && isName(open, close))
        }

        /// "__init__" is a name, "__Note__" is bold.
        func isName(_ open: Run, _ close: Run) -> Bool {
            let inside = text[(open.start + 2)..<close.start]
            guard inside.allSatisfy(PlainPreview.isASCIIWord) else { return false }
            if open.before == "." || open.before == "/" || close.after == "(" || close.after == "/" { return true }
            if close.after == ".", let next = at(close.start + 3), PlainPreview.isASCIIWord(next) { return true }
            return PlainPreview.names.contains(PlainPreview.string(inside))
        }

        /// Whether a run that was not paired is text. A single mark is ("5* hotel"); two are emphasis that was not
        /// closed, unless they stand between words ("2**3", "a ** b"), in a path ("src/**") or hide something ("****1234").
        func keeps(_ run: Run) -> Bool {
            guard run.size == 2 || run.size == 3 else { return true }
            // Part of it was paired.
            if run.count < run.size { return false }
            if run.before == "/" || run.after == "/" { return true }
            if run.mark == "_" {
                if let after = run.after, PlainPreview.isASCIIWord(after), !("A"..."Z").contains(after) { return true }
                if run.closes, let before = run.before, PlainPreview.isASCIIWord(before) { return true }
            }
            if run.start + run.size == text.count, isLast { return false }
            // "f(**options)", "int **p;"
            let next = text[(run.start + run.size)...].drop(while: PlainPreview.isASCIIWord).first
            if run.opens, let next, ")];=".unicodeScalars.contains(next) { return true }
            return run.opens == run.closes
        }
    }

    private static let names: Set<String> = [
        "init", "main", "name", "file", "dict", "call", "str", "repr", "all", "doc", "class", "new", "del", "enter", "exit", "iter", "next", "len", "eq", "hash",
        "version", "pycache", "dirname", "filename", "typename", "proto", "tests", "mocks", "snapshots", "fixtures", "getattr", "setattr", "getitem", "setitem",
    ]

    private static func isWord(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isAlphabetic || scalar.properties.numericType != nil }
    private static func isASCIIWord(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "_"
    }

    private static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: true
        default: false
        }
    }
}
