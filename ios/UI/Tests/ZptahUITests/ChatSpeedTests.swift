import XCTest
@testable import ZptahUI
@testable import ZptahWire

/// What is kept so that a long chat opens and grows without stopping the screen, and when it is made anew.
final class ChatSpeedTests: XCTestCase {
    private let ref = ChatRef(.session, id: "x", title: "X")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }()

    private func turn(_ n: Int, _ text: String = "Done", error: Bool = false, live: Bool = false) -> Wire.Object {
        let start = (now.timeIntervalSince1970 - 60) * 1000
        return ["id": "t\(n)", "stampAt": start, "durationMs": 5000, "items": [
            ["type": "user", "id": "u", "text": "Question \(n)"],
            ["type": "header", "id": "h", "live": live, "startedAt": start, "durationMs": 5000, "entries": [["type": "phase", "kind": "edit", "title": "Changed a.ts"]]],
            ["type": error ? "notice" : "text", "id": "a", "text": text, "error": error],
        ] as [Wire.Object]]
    }

    private func check(_ rows: ChatRows, _ turns: [Wire.Object], speaker: MonoSummary? = nil, now: Date? = nil, reads: Int, _ what: String, line: UInt = #line) {
        let before = rows.reads
        let result = rows.rows(turns, speaker: speaker, ref: ref, now: now ?? self.now, calendar: calendar)
        XCTAssertEqual(result, Wire.chat(turns: turns, speaker: speaker, ref: ref, now: now ?? self.now, calendar: calendar), what, line: line)
        XCTAssertEqual(rows.reads - before, reads, "turns read: \(what)", line: line)
    }

    func testOnlyChangedTurnsAreReadAgain() {
        let rows = ChatRows()
        check(rows, (1...5).map { turn($0) }, reads: 5, "first")
        check(rows, (1...5).map { turn($0) }, reads: 0, "the same again")
        check(rows, (1...4).map { turn($0) } + [turn(5, "Done now")], reads: 1, "the last one grew")
        check(rows, [turn(1), turn(2, "Edited")] + (3...4).map { turn($0) } + [turn(5, "Done now")], reads: 1, "one in the middle changed")
        check(rows, [turn(0), turn(1), turn(2, "Edited"), turn(3), turn(4), turn(5, "Done now")], reads: 1, "an earlier one was put in above")
        check(rows, [turn(4), turn(3)], reads: 1, "another order, and another one is last")
        check(rows, [turn(1), turn(3)], reads: 1, "one that was gone is read when it is back")
    }

    func testAnErrorThatIsNoLongerLastBecomesALine() {
        let rows = ChatRows()
        check(rows, [turn(1, "Broken", error: true)], reads: 1, "it stopped the chat")
        check(rows, [turn(1, "Broken", error: true), turn(2)], reads: 2, "the chat went on")
    }

    func testRowsFollowTheDayAndTheSpeaker() {
        let rows = ChatRows(), turns = [turn(1), turn(2)]
        var mono = MonoSummary(id: "m", name: "Pixel", look: MonoLook(.ghost, MonoLook.blue), line: "", activity: .idle, at: nil)
        check(rows, turns, reads: 2, "a session")
        check(rows, turns, speaker: mono, reads: 2, "a Mono")
        mono.name = "Atlas"
        check(rows, turns, speaker: mono, reads: 2, "renamed")
        check(rows, turns, speaker: mono, now: now.addingTimeInterval(86_400), reads: 2, "Today became Yesterday")
    }

    func testARunningTurnIsReadEachTime() {
        let rows = ChatRows(), turns = [turn(1), turn(2, live: true)]
        check(rows, turns, reads: 2, "first")
        check(rows, turns, now: now.addingTimeInterval(30), reads: 1, "its time goes on")
    }

    func testAMarkdownTextIsReadOnceAndAChangedOneAnew() async {
        let text = "One **bold** word \(UUID()) and https://example.com/a"
        XCTAssertFalse(MarkdownContent.isKept(text))
        let item = ChatItem(id: "a", .text(text))
        // As the app does it: away from the main thread, before the row is drawn.
        await Task.detached { XCTAssertFalse(Thread.isMainThread); MarkdownContent.prepare([item]) }.value
        XCTAssertTrue(MarkdownContent.isKept(text))
        XCTAssertTrue(MarkdownContent.of(text) === MarkdownContent.of(text))
        let grown = text + " and more"
        XCTAssertFalse(MarkdownContent.isKept(grown))
        XCTAssertEqual(MarkdownContent.of(grown).blocks, [.paragraph(grown)])
        let words = MarkdownContent.of(text).inline(text)
        XCTAssertTrue(words.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
        XCTAssertTrue(words.runs.contains { $0.link == URL(string: "https://example.com/a") })
    }

    func testTheWordsOfEveryBlockAreReady() {
        let content = MarkdownContent("# *A*\n\n- *b*\n\n> *c*\n\n| *d* |\n|---|\n| *e* |\n\n*f*")
        for word in ["*A*", "*b*", "*c*", "*d*", "*e*", "*f*"] { XCTAssertEqual(String(content.inline(word).characters), String(word.dropFirst().dropLast())) }
    }

    @MainActor func testMessagesWaitUntilThePageHasSlidIn() async {
        let chat = ChatStore(ref)
        var shown: [Int] = []
        chat.afterSlide { shown.append(0) }
        XCTAssertEqual(shown, [0], "no page slides")
        chat.slideIn(for: .milliseconds(60))
        chat.afterSlide { shown.append(1) }
        chat.afterSlide { shown.append(2) }
        XCTAssertEqual(shown, [0])
        let end = Date().addingTimeInterval(5)
        while shown.count < 2, Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(shown, [0, 2], "the newest state, once")
        chat.afterSlide { shown.append(3) }
        XCTAssertEqual(shown, [0, 2, 3])
    }
}
