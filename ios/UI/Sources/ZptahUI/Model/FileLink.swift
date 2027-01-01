import Foundation

/// The files a chat names, in links and in inline code. Text only: nothing is read here, and the computer decides what
/// opens. After web/app/src/features/markdown/fileLinks.ts, but stricter: a tap must not wait on `console.log`.
enum FileLink {
    /// `:12`, `:12:3`, `#L12`, `#L12-L20`
    private static let place = try? NSRegularExpression(pattern: #"(?::\d{1,9}(?::\d{1,9})?|#L\d{1,9}(?:C\d{1,9})?(?:-L?\d{1,9}(?:C\d{1,9})?)?)$"#)

    private static let extensions: Set<String> = MediaType.extensions.union([
        "md", "markdown", "mdx", "txt", "rst", "adoc", "log", "csv", "tsv", "diff", "patch",
        "html", "htm", "css", "scss", "sass", "less", "svg", "png", "jpg", "jpeg", "gif", "webp", "pdf",
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts", "vue", "svelte", "astro", "map",
        "json", "jsonc", "json5", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf", "config", "lock", "xml", "plist", "properties",
        "swift", "m", "mm", "h", "c", "cc", "cpp", "cxx", "hpp", "cs", "fs", "rs", "go", "py", "pyi", "ipynb", "rb", "php", "java", "kt", "kts",
        "scala", "clj", "ex", "exs", "erl", "hs", "ml", "lua", "pl", "r", "jl", "dart", "zig", "nim", "sol", "sql", "graphql", "gql", "proto",
        "sh", "bash", "zsh", "fish", "ps1", "bat", "cmd", "tf", "tfvars", "hcl", "nix", "gradle", "cmake", "mk", "dockerfile",
        "entitlements", "pbxproj", "xcconfig", "storyboard", "strings", "service", "tpl", "tmpl", "j2", "ejs", "hbs",
    ])
    private static let names: Set<String> = ["Dockerfile", "Makefile", "Gemfile", "Rakefile", "Procfile", "LICENSE", "README", "CHANGELOG", "CODEOWNERS"]
    private static let hidden: Set<String> = [".gitignore", ".gitattributes", ".dockerignore", ".editorconfig", ".prettierrc", ".prettierignore", ".eslintrc", ".eslintignore", ".nvmrc", ".babelrc"]
    /// Members and products that end like a file: `console.log`, `res.json`, `Node.js`.
    private static let notFiles: Set<String> = [
        "console.log", "math.log", "logger.log", "log.log", "res.json", "response.json", "req.json", "request.json", "array.map", "items.map", "list.map",
        "node.js", "next.js", "vue.js", "nuxt.js", "react.js", "three.js", "d3.js", "express.js", "chart.js", "alpine.js", "ember.js", "backbone.js", "asp.net",
    ]
    /// None of these stands in a path an agent names; they are patterns, templates and code.
    private static let code = CharacterSet(charactersIn: "*?<>|\"'`,;={}$!&^").union(.newlines).union(.controlCharacters)

    /// Without the line an agent adds to a path.
    static func withoutPlace(_ path: String) -> String {
        guard let place, let found = place.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)), let range = Range(found.range, in: path) else { return path }
        return String(path[..<range.lowerBound])
    }

    /// The path a piece of inline code names, or `nil` for ordinary code.
    static func path(inCode text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let spaced = text.contains(where: \.isWhitespace)
        guard !text.isEmpty, text.count <= (spaced ? 1024 : 240), !text.hasPrefix("//"), text.rangeOfCharacter(from: code) == nil else { return nil }
        let path = withoutPlace(text)
        if spaced, !isSpacedPath(path) { return nil }
        // An address, or `name: value` of any kind. A Windows drive is the one colon a path has.
        guard !path.dropFirst(isDrive(path) ? 2 : 0).contains(":") else { return nil }
        let parts = path.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        guard let name = parts.last, !name.isEmpty, !parts.contains("..") else { return nil }
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || "_%@+().~-[]".contains($0) || $0.isWhitespace }) else { return nil }
        if names.contains(name) || hidden.contains(name) { return path }
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return nil }
        let end = name[name.index(after: dot)...].lowercased()
        guard extensions.contains(end) else { return nil }
        if parts.count == 1 {
            // Alone, `a.m` or `x.map` is more often code than a file.
            if notFiles.contains(name.lowercased()) || end == "map" && name.filter({ $0 == "." }).count < 2 { return nil }
            if end.count == 1, end != "c", end != "h" { return nil }
            if name.distance(from: name.startIndex, to: dot) < 2 { return nil }
        }
        return path
    }

    private static func isDrive(_ path: String) -> Bool {
        path.count > 2 && path.first?.isLetter == true && path.dropFirst().first == ":" && "\\/".contains(path.dropFirst(2).first ?? " ")
    }

    /// Whether code with spaces is one absolute path as a whole, and not a command with its arguments.
    private static func isSpacedPath(_ path: String) -> Bool {
        guard path.hasPrefix("/") || path.hasPrefix("~/") || isDrive(path) else { return false }
        // `/usr/bin/foo /etc/x.txt`: no folder or file begins or ends with a space.
        let parts = path.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" })
        guard parts.allSatisfy({ $0.first?.isWhitespace != true && $0.last?.isWhitespace != true }) else { return false }
        let words = path.split(whereSeparator: \.isWhitespace).map(String.init)
        // `/usr/bin/python3 tools/run.py`
        let program = words[0].split(separator: "/").dropLast()
        if program.contains("bin") || program.contains("sbin") { return false }
        // Options, `./other` and, after a script or an input file, what it is given.
        if words.dropFirst().contains(where: { ($0.hasPrefix("-") && $0.count > 1) || $0.hasPrefix("./") || $0.hasPrefix(".\\") }) { return false }
        return !words.dropLast().contains { word in
            let name = word.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? word
            guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return false }
            return extensions.contains(name[name.index(after: dot)...].lowercased())
        }
    }

    /// A path as an address, which `path(of:)` reads back.
    static func url(_ path: String) -> URL? {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ":"))).flatMap { URL(string: $0) }
    }

    /// The path a link of a chat names, or `nil` when it is an address of another kind.
    static func path(of url: URL) -> String? {
        let scheme = url.scheme?.lowercased()
        if scheme == nil || scheme == "file" {
            let path = withoutPlace(url.path(percentEncoded: false))
            return path.isEmpty ? nil : path
        }
        // "notes.md:12" reads as an address with the scheme "notes.md".
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        let path = withoutPlace(text)
        return scheme?.contains(".") == true && path != text && !path.contains(":") ? path : nil
    }
}
