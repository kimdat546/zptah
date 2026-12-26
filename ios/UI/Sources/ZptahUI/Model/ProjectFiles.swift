import Foundation

/// One row of a folder of a working copy. The computer leaves hidden files out.
public struct ProjectEntry: Identifiable, Hashable, Sendable {
    public var name: String
    public var isDirectory: Bool
    /// Ignored by git.
    public var ignored: Bool
    public var id: String { name }
    public init(name: String, isDirectory: Bool, ignored: Bool = false) {
        self.name = name
        self.isDirectory = isDirectory
        self.ignored = ignored
    }
}

/// A file a search found, by its path relative to the working copy.
public struct FileMatch: Identifiable, Hashable, Sendable {
    public var path: String
    public var id: String { path }
    public init(path: String) { self.path = path }
    public var name: String { ProjectPath.name(path) }
    public var folder: String { ProjectPath.folder(path) }
}

public enum ProjectPath {
    public static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
    public static func folder(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
    public static func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : "\(folder)/\(name)" }
}

/// A piece of a line in one colour, as the computer's highlighter sends it.
public struct CodeRun: Hashable, Sendable {
    public var text: String
    /// 0xRRGGBB; `nil` for the plain colour.
    public var color: UInt32?
    public init(_ text: String, _ color: UInt32? = nil) {
        self.text = text
        self.color = color
    }
}

public struct ProjectFile: Equatable, Sendable {
    /// Where the computer found it, which may differ from the path asked for.
    public var path: String
    public var text: String
    /// Only the first part was sent.
    public var truncated: Bool
    public var lines: [[CodeRun]]
    public init(path: String, text: String, truncated: Bool = false, runs: [[CodeRun]]? = nil) {
        self.path = path
        self.text = text
        self.truncated = truncated
        if let runs, !runs.isEmpty {
            lines = runs
        } else {
            // A CRLF pair is one character to Swift, and a new line like any other.
            var parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { [CodeRun(String($0))] }
            if parts.count > 1, text.last?.isNewline == true { parts.removeLast() }
            lines = parts
        }
    }
}

/// Why a file or a folder does not open, as the computer says it.
public enum FileFailure: Error, Equatable, Sendable {
    /// Keys, tokens and `.env` files stay on the computer.
    case hidden
    case outside
    /// The computer names the largest size it opens, not the file's.
    case tooLarge(megabytes: Int?)
    case binary
    case missing
    case busy
    case offline
    case notRepository
    case unreadable
    /// The computer is too old to send this kind of file.
    case notOffered

    public static func from(code: String, message: String) -> FileFailure {
        if code == "path_denied" { return .hidden }
        if code == "busy" { return .busy }
        if message.lowercased().contains("not a git repository") { return .notRepository }
        if message.contains("outside the project") { return .outside }
        if message.hasPrefix("File is too large") {
            let number = message.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
            return .tooLarge(megabytes: number)
        }
        if message.hasPrefix("Binary files") || message.contains("not valid UTF-8") { return .binary }
        if message.hasPrefix("No such file") || message == "Not a file" { return .missing }
        return .unreadable
    }

    /// Whether the same question can get another answer.
    var canRetry: Bool {
        switch self {
        case .busy, .offline, .missing, .unreadable: true
        case .hidden, .outside, .tooLarge, .binary, .notRepository, .notOffered: false
        }
    }
}

extension FileFailure: LocalizedError {
    /// Why `chat.mentionedFile` was refused, which says it with a code.
    public static func mentioned(code: String, message: String) -> FileFailure {
        switch code {
        case "path_denied": .hidden
        case "forbidden": .outside
        case "not_found": .missing
        case "too_large": .tooLarge(megabytes: nil)
        case "busy", "rate_limited": .busy
        case "unsupported", "unknown_method", "method_not_found": .notOffered
        default: from(code: code, message: message)
        }
    }

    /// In one sentence, for the pages of pictures and web pages.
    public var errorDescription: String? {
        switch self {
        case .hidden: "Keys, tokens and .env files are not shown on the phone."
        case .outside: "Only files named in this chat open here."
        case .tooLarge(let megabytes?): "Files over \(megabytes) MB open on the computer."
        case .tooLarge: "It is too large for the phone. Open it on the computer."
        case .binary: "The phone cannot show this kind of file."
        case .missing: "It may have been moved or deleted."
        case .busy: "The computer is busy. Try again in a moment."
        case .offline: "The computer is offline."
        case .notRepository, .unreadable: "The computer could not read it."
        case .notOffered: "Update zptah on the computer to open files of a chat."
        }
    }
}

extension ProjectFile {
    /// What the phone draws of a long file; the rest is still handed on when it is shared.
    static let shown = 1 << 20

    /// The text of a file a chat named, or `nil` when it is not text.
    init?(named path: String, data: Data) {
        guard !data.prefix(8192).contains(0) else { return nil }
        let cut = data.count > Self.shown
        self.init(path: path, text: String(decoding: data.prefix(Self.shown), as: UTF8.self), truncated: cut)
    }
}
