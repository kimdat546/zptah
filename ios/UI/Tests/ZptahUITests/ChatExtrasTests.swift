import XCTest
@testable import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// Files named in a chat, what a turn did, and the user's own messages.
@MainActor
final class ChatExtrasTests: XCTestCase {
    // MARK: Files

    func testPathsInCodeAreFound() {
        for (code, path) in [
            ("src/auth/session.ts", "src/auth/session.ts"), ("src/auth/session.ts:12", "src/auth/session.ts"), ("a/b.swift:12:3", "a/b.swift"),
            ("README.md", "README.md"), ("docs/x.md#L10-L20", "docs/x.md"), ("/Users/me/notes.txt", "/Users/me/notes.txt"), ("~/plan.md", "~/plan.md"),
            ("Dockerfile", "Dockerfile"), ("ci/Makefile", "ci/Makefile"), (".gitignore", ".gitignore"), ("app/[id]/page.tsx", "app/[id]/page.tsx"),
            ("C:\\work\\a.cs", "C:\\work\\a.cs"), ("docs/hướng-dẫn.md", "docs/hướng-dẫn.md"), ("foo.test.ts", "foo.test.ts"),
        ] {
            XCTAssertEqual(FileLink.path(inCode: code), path, code)
        }
    }

    func testOrdinaryCodeIsNoLink() {
        for code in [
            "console.log", "Math.log", "foo.bar", "user.name", "array.map", "res.json", "Node.js", "npm test", "git log", "x = a.ts", "*.swift", "src/**/*.ts",
            "https://example.com/a.html", "mailto:me@example.com", "../secrets.md", "a/../b.md", "//host/a.md", "src/", "main", "origin/main", "v1.2.3", "10.0.0.1",
            "application/json", "foo(bar.ts)", "$HOME/a.ts", "{a.ts}", "a.m", ".ts", "", "license", "String.count", "key:value.md", String(repeating: "a", count: 300) + ".md",
        ] {
            XCTAssertNil(FileLink.path(inCode: code), code)
        }
    }

    func testAPathSurvivesItsAddress() throws {
        for path in ["src/a.ts", "/tmp/50%.md", "C:\\work\\a.cs", "app/[id]/page.tsx", "docs/hướng-dẫn.md", "a+b.md"] {
            XCTAssertEqual(FileLink.path(of: try XCTUnwrap(FileLink.url(path), path)), path)
        }
        XCTAssertEqual(FileLink.path(of: URL(string: "file:///tmp/a.md")!), "/tmp/a.md")
        XCTAssertEqual(FileLink.path(of: URL(string: "src/a.ts:12")!), "src/a.ts")
        XCTAssertEqual(FileLink.path(of: URL(string: "src/a.ts#L12")!), "src/a.ts")
        XCTAssertEqual(FileLink.path(of: URL(string: "notes.md:12")!), "notes.md")
        for other in ["mailto:me@example.com", "tel:12", "shortcuts://run", "javascript:1", "#top"] { XCTAssertNil(FileLink.path(of: URL(string: other)!), other) }
    }

    func testAFileInCodeIsALinkOnlyWhereItOpens() {
        let text = "See `src/a.ts:3`, `console.log` and [docs](https://example.com)."
        let content = MarkdownContent(text)
        XCTAssertEqual(content.inline(text).runs.compactMap(\.link), [URL(string: "src/a.ts")!, URL(string: "https://example.com")!])
        XCTAssertEqual(content.inline(text, files: false).runs.compactMap(\.link), [URL(string: "https://example.com")!])
        XCTAssertEqual(String(content.inline(text, files: false).characters), "See src/a.ts:3, console.log and docs.")
    }

    func testWhyAFileOfAChatDoesNotOpen() {
        for (code, failure) in [
            ("path_denied", FileFailure.hidden), ("forbidden", .outside), ("not_found", .missing), ("too_large", .tooLarge(megabytes: nil)), ("busy", .busy), ("else", .unreadable),
        ] {
            XCTAssertEqual(FileFailure.mentioned(code: code, message: "x"), failure)
            XCTAssertFalse(failure.localizedDescription.contains("FileFailure"), "words, not a type")
        }
    }

    func testTextIsCutAndBinaryIsNoText() throws {
        XCTAssertNil(ProjectFile(named: "a", data: Data([1, 0, 2])))
        let short = try XCTUnwrap(ProjectFile(named: "a", data: Data("one\ntwo\n".utf8)))
        XCTAssertEqual(short.lines.count, 2)
        XCTAssertFalse(short.truncated)
        let long = try XCTUnwrap(ProjectFile(named: "a", data: Data(repeating: 65, count: ProjectFile.shown + 1)))
        XCTAssertTrue(long.truncated)
        XCTAssertEqual(long.text.utf8.count, ProjectFile.shown)
    }
}
