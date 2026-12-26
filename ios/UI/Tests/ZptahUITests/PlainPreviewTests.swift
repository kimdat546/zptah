import XCTest
@testable import ZptahShared
@testable import ZptahUI
@testable import ZptahWire

/// The words of a Markdown message where only a short piece of it is shown.
final class PlainPreviewTests: XCTestCase {
    private func check(_ cases: [(String, String)], line: UInt = #line) {
        for (markdown, words) in cases { XCTAssertEqual(PlainPreview.line(markdown), words, markdown, line: line) }
    }

    func testMarksGoAndWordsStay() {
        check([
            ("**Habit report** for `ios/App/Sources/my_file.swift`", "Habit report for ios/App/Sources/my_file.swift"),
            ("***Both*** and **bold *nested* text** and *it **in** it* ~~old~~", "Both and bold nested text and it in it old"),
            ("**[The `docs`](https://x.test/a_(b)?q=1 \"T\")** and ![a chart](c.png) <https://x.test/a_b>", "The docs and a chart https://x.test/a_b"),
            ("[a][1] and arr[0][2] and [x]\n\n[1]: https://x.test", "a and arr[0][2] and [x]"),
            ("> **Note**\n> - [x] one\n> 1. two\n\n---\n\nTitle\n=====\n## Part ##", "Note one two Title Part"),
            ("**a\nb** c", "a b c"),
            ("\\*not\\* bold", "*not* bold"),
            ("Two\r\nlines :emo[happy]", "Two lines"),
            ("", ""),
        ])
    }

    func testVietnameseAndOtherLanguages() {
        check([
            ("## Báo cáo **thói quen**\n\n- Đã chạy `npm test` ✅\n- *Tất cả* đều ổn", "Báo cáo thói quen Đã chạy npm test ✅ Tất cả đều ổn"),
            ("Đây là **phần (rất) dài** và (**ghi chú** nhỏ), xem [tài liệu](https://x.test/đ)", "Đây là phần (rất) dài và (ghi chú nhỏ), xem tài liệu"),
            ("**Báo cáo:**kết quả", "Báo cáo:kết quả"),
            ("これは**重要**です", "これは重要です"),
        ])
    }

    func testEmoji() {
        check([("👩‍👩‍👧 **Xong** 🎉 1️⃣ *️⃣ #️⃣ ❤️", "👩‍👩‍👧 Xong 🎉 1️⃣ *️⃣ #️⃣ ❤️"), ("**🎉**", "🎉")])
        let family = String(repeating: "👩‍👩‍👧", count: 40)
        XCTAssertEqual(PlainPreview.line("**\(family)**", max: 10), String(repeating: "👩‍👩‍👧", count: 10) + "…", "cut between characters")
    }

    func testCodeAndTables() {
        check([
            ("Run\n```swift\nlet a = b * c // **x**\n```\nthen", "Run let a = b * c // **x** then"),
            ("`` a`b `` and `rm *` and `**x**`", "a`b and rm * and **x**"),
            ("| File | Lines |\n|---|---:|\n| `a_b.ts` | **7** |\n| c \\| d | 8 |\n\nDone", "File · Lines a_b.ts · 7 c | d · 8 Done"),
            ("a | b\n--|--\n1 | 2", "a · b 1 · 2"),
            ("ls | grep x || true", "ls | grep x || true"),
        ])
    }

    func testNamesAndRealAsterisksStay() {
        for text in [
            "snake_case_name __init__.py and __dirname, foo._bar_ MAX_*", "2 * 3 * 4, 2*3*4, 2**8, 5* hotel, a ** b, ****1234",
            "src/*.rs and lib/*.ts, **/*.swift, src/**", "f(*args, **kwargs)", "char *p = &x; int **pp;", "-5 degrees #12 +1", "2024. was good", "a < b > c", "~/work ~5",
        ] { XCTAssertEqual(PlainPreview.line(text), text) }
        check([("**/usr/bin** is _a path_", "/usr/bin is a path")])
    }

    func testMarksThatAreNotWrittenToTheirEnd() {
        check([
            ("**Habit rep", "Habit rep"), ("**Habit report*", "Habit report"), ("Done **", "Done"), ("Done `src/a_b", "Done src/a_b"), ("(**Báo", "(Báo"),
            ("See [the rep", "See the rep"), ("See [the report](https://exa", "See the report"), ("See [the report]", "See [the report]"), ("Look ![", "Look"), ("Look [", "Look"),
            ("```swi", ""), ("Text\n```swift\nlet a", "Text let a"), ("Text\n``", "Text"), ("Text\n-", "Text"), ("Text\n##", "Text"), ("| a | b", "a · b"), ("Hi :emo[hap", "Hi"),
        ])
        // Whatever has arrived, no mark of this answer is ever seen, and nothing but marks is missing.
        let answer = "## Báo cáo\n\n**Đã xong** với `my_file.ts`, xem [tài liệu](https://x.test/a).\n\n- *Một* 🎉\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```\nlet a\n```"
        for end in answer.indices {
            // "[tài liệu]" alone could be words in brackets: they stay until the target begins.
            let shown = PlainPreview.line(String(answer[..<end])).replacingOccurrences(of: "[tài liệu]", with: "")
            XCTAssertNil(shown.rangeOfCharacter(from: CharacterSet(charactersIn: "`#|[]")), shown)
            XCTAssertFalse(shown.contains("**"), shown)
        }
        XCTAssertEqual(PlainPreview.line(answer), "Báo cáo Đã xong với my_file.ts, xem tài liệu. Một 🎉 A · B 1 · 2 let a")
    }

    func testLinesKeepTheirBreaks() {
        XCTAssertEqual(PlainPreview.lines("# A\n\n- *b*\n  c\n\n```\nx\n\ny\n```"), "A\nb\nc\nx\ny")
        XCTAssertEqual(PlainPreview.lines(String(repeating: "x", count: 300), max: 280), String(repeating: "x", count: 280) + "…")
    }

    /// A long message costs what a short one does: only its start is read.
    func testALongMessageIsNotReadToItsEnd() {
        let part = "**Bold** `code_x` and [a](https://x.test/b) | text\n\n"
        let picture = "![x](data:image/png;base64," + String(repeating: "QUJD", count: 500_000) + ")"
        let texts = [String(repeating: part, count: 40_000), picture, String(repeating: "[", count: 500_000), String(repeating: "*a ", count: 500_000), String(repeating: "` `` ", count: 500_000)]
        XCTAssertTrue((PlainPreview.max - 1...PlainPreview.max + 1).contains(PlainPreview.line(texts[0]).count))
        let start = Date()
        for text in texts { for _ in 0..<20 { _ = PlainPreview.line(text) } }
        // 100 of them take well under 0.5 s without optimization; reading to the end would take minutes.
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    // MARK: Where it is used

    func testMonoAndSessionRows() {
        let json: Wire.Object = [
            "monos": [["id": "m", "name": "Pixel_2", "status": "idle", "lastMessage": "**Habit report** saved to `docs/my_report.md`\n\n- done"]] as [Wire.Object],
            "sessions": [["id": "s", "title": "Fix **login** in `my_file.ts`", "waiting": "question"]] as [Wire.Object],
        ]
        let workspace = Wire.workspace(json)
        XCTAssertEqual(workspace.monos.first?.line, "Habit report saved to docs/my_report.md done")
        XCTAssertEqual(workspace.monos.first?.name, "Pixel_2")
        XCTAssertEqual(workspace.sessions.first?.title, "Fix login in my_file.ts")
        guard case .waiting(let waiting)? = workspace.inbox.first else { return XCTFail("nothing waits") }
        XCTAssertEqual(waiting.title, "Fix login in my_file.ts")
        let found = SearchResults("habit report saved to docs", scope: .all, monos: workspace.monos, sessions: [], projects: [])
        XCTAssertEqual(found.monos.map(\.id), ["m"], "found by the words that are seen")
    }

    func testNotifications() {
        var payload = NotificationPayload(kind: .finished, desktopId: "d", desktopName: "Studio Mac", chat: ChatRef(.session, id: "s", title: "Login"))
        payload.text = "**Done** with `a_b.ts`\n\n- one"
        XCTAssertEqual(NotificationText.alert(payload).body, "Finished. Done with a_b.ts one")
        XCTAssertEqual(HeldNotification.words(payload, signedIn: true, canControl: true, now: Date()).text.map(\.text).joined(), "Done with a_b.ts\none")
        payload.text = "**bad\u{202E}**"
        XCTAssertEqual(NotificationText.alert(payload).body, "Finished. bad<U+202E>", "hidden characters are still marked")
        payload.text = "```\n```"
        XCTAssertEqual(NotificationText.alert(payload).body, "Finished")
        // What an approval asks for is not touched.
        payload.kind = .approval
        payload.risk = .low
        payload.summary = "Run `rm **/x`"
        XCTAssertTrue(NotificationText.alert(payload).body.contains("Run `rm **/x`"))
    }

    @MainActor func testLiveActivityAndReplyQuote() {
        let turn = TurnActivity(desktopId: "d", desktopName: "Mac", target: "session", chatId: "s", title: "Login", project: nil)
        XCTAssertEqual(TurnActivityParts(turn: turn, state: .init(phase: .waiting, line: "Keep **both**?", startedAt: 0), hide: false).line, "Keep both?")
        XCTAssertEqual(ChatStore.message("yes", replyingTo: "## Plan\n\n- **Keep** `a_b`"), "> Plan\n> Keep a_b\n\nyes")
        XCTAssertEqual(ChatStore.message("yes", replyingTo: "```\n```"), "yes")
    }
}
