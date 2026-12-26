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

    // MARK: What a turn did

    private func object(_ text: String) throws -> Wire.Object { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Wire.Object) }

    private func rows(_ items: String, speaker: MonoSummary? = nil) throws -> [ChatItem] {
        Wire.rows(of: try object(#"{"id":"t","items":[\#(items)]}"#), isLast: true, speaker: speaker, ref: ChatRef(.session, id: "s", title: "S"), now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testNotesAndLabelsOfATurnAreInItsActivityAndNotInTheChat() throws {
        let rows = try rows("""
        {"type":"header","id":"h","live":false,"durationMs":5000,"entries":[
          {"type":"prose","id":"r1","text":"First I look."},
          {"type":"phase","id":"p1","kind":"research","title":"Read 2 files","steps":[{"id":"1","label":"Read a.ts"},{"id":"2","label":"Read b.ts","failed":true}]},
          {"type":"prose","id":"r2","text":""},
          {"type":"prose","id":"r3","text":"Now I change it."},
          {"type":"phase","id":"p2","kind":"edit","steps":[{"id":"3","label":"Edited a.ts"}]}]},
        {"type":"text","id":"x","text":"Done"}
        """)
        XCTAssertEqual(rows.count, 2, "the chat is as long as before")
        guard case .work(let label, _, let detail?) = rows[0].content else { return XCTFail("no work line") }
        XCTAssertEqual(label, "Worked for 5s · 3 steps")
        XCTAssertEqual(detail.steps.map(\.label), ["Read 2 files", "Edited a.ts"])
        let read = detail.entries.map { entry -> String in
            switch entry {
            case .note(_, let text): text
            case .phase(let step, let calls): "\(step.label): \(calls.map { $0.label + ($0.failed ? "!" : "") }.joined(separator: ", "))"
            }
        }
        XCTAssertEqual(read, ["First I look.", "Read 2 files: Read a.ts, Read b.ts!", "Now I change it.", "Edited a.ts: Edited a.ts"])
        XCTAssertEqual(Set(detail.entries.map(\.id)).count, 4, "one id each")
    }

    func testATurnWithOnlyNotesCanBeOpened() throws {
        let rows = try rows(#"{"type":"header","id":"h","live":false,"durationMs":5000,"entries":[{"type":"prose","id":"r","text":"A note"}]}"#)
        guard case .work(_, _, let detail?) = rows.first?.content else { return XCTFail("nothing to open") }
        XCTAssertEqual(detail.entries.count, 1)
    }

    // MARK: The user's own messages

    func testTheTimeReactionAndChiefOfAnOwnMessage() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000).formatted(date: .omitted, time: .shortened)
        let rows = try rows("""
        {"type":"user","id":"a","text":"One","at":1800000000000,"compact":true},
        {"type":"user","id":"b","text":"Two","at":1800000000000,"reaction":"🙌"},
        {"type":"user","id":"c","text":"Three","chiefRelay":{"proposalId":"p","instruction":"Three","chiefName":"Chief"}},
        {"type":"user","id":"d","text":"Four","chiefRelay":{"chiefName":"Chief"}}
        """)
        XCTAssertEqual(rows.map(\.content), [.user("One"), .user("Two"), .user("Three"), .user("Four")])
        XCTAssertEqual(rows.map(\.own), [nil, .init(time: at, reaction: "🙌"), .init(via: "Chief"), nil])
    }

    func testAReactionThatComesLaterChangesTheRow() throws {
        let reader = ChatRows(), ref = ChatRef(.mono, id: "m", title: "M")
        let read = { (more: String) throws -> [ChatItem] in
            reader.rows([try self.object(#"{"id":"t","items":[{"type":"user","id":"a","text":"One"\#(more)}]}"#)], speaker: nil, ref: ref, now: .now)
        }
        XCTAssertNil(try read("").first?.own)
        XCTAssertEqual(try read(#","reaction":"👍""#).first?.own?.reaction, "👍")
    }
}
