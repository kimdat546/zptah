import XCTest
@testable import ZptahUI

/// Where a chat is read from, without a screen.
final class ChatScrollTests: XCTestCase {
    private func at(_ above: CGFloat, of content: CGFloat, page: CGFloat = 600, byHand: Bool = false) -> ChatScroll.Metrics {
        .init(above: above, below: content - page - above, content: content, page: page, byHand: byHand)
    }

    private func step(_ scroll: inout ChatScroll, _ now: ChatScroll.Metrics, isEmpty: Bool = false, top: Bool = false, older: Bool = true, loading: Bool = false) -> ChatScroll.Step {
        scroll.moved(to: now, isEmpty: isEmpty, opensAtTop: top, hasOlder: older, isLoading: loading)
    }

    func testOpeningGoesToTheEndAndLoadsNothing() {
        var scroll = ChatScroll()
        XCTAssertEqual(step(&scroll, at(0, of: 100), isEmpty: true), .none)
        // The first messages are there, and not laid out yet: this is no short chat that needs more.
        XCTAssertEqual(step(&scroll, at(0, of: 100)), .none)
        // The first layout of a long chat is at its top: the row of earlier messages is on screen for a moment.
        XCTAssertEqual(step(&scroll, at(0, of: 9000)), .toEnd)
        XCTAssertTrue(scroll.follows)
        // The estimated heights are corrected as rows are laid out.
        XCTAssertEqual(step(&scroll, at(8400, of: 12000)), .toEnd)
        XCTAssertEqual(step(&scroll, at(11400, of: 12000)), .none)
        XCTAssertTrue(scroll.follows && scroll.atEnd)
    }

    func testTheKeyboardAndALongerAnswerKeepTheEnd() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8400, of: 9000))
        XCTAssertEqual(step(&scroll, at(8400, of: 9000, page: 300)), .toEnd)
        XCTAssertEqual(step(&scroll, at(8700, of: 9500, page: 300)), .toEnd)
        XCTAssertEqual(step(&scroll, at(8900, of: 9500, page: 300)), .none, "on its way")
        XCTAssertEqual(step(&scroll, at(9184, of: 9500, page: 300)), .none, "still on its way")
        XCTAssertEqual(step(&scroll, at(9184, of: 9500, page: 300)), .toEnd, "at rest, the margin under the last message is missing")
        XCTAssertTrue(scroll.isLate)
        XCTAssertEqual(step(&scroll, at(9199.6, of: 9500, page: 300)), .none, "the very end")
        XCTAssertFalse(scroll.isLate)
        XCTAssertEqual(step(&scroll, at(9200, of: 9523, page: 300)), .toEnd, "one more line")
        _ = step(&scroll, at(9223, of: 9523, page: 300))
        XCTAssertEqual(step(&scroll, at(9223, of: 9523, page: 290)), .toEnd, "the message box grew by less than a line")
    }

    func testMovedByHandItStaysAndLoadsOnlyNearTheTop() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8400, of: 9000))
        XCTAssertEqual(step(&scroll, at(5000, of: 9000, byHand: true)), .none)
        XCTAssertFalse(scroll.follows)
        XCTAssertEqual(step(&scroll, at(5000, of: 9800)), .none, "a new message does not move it")
        XCTAssertEqual(step(&scroll, at(500, of: 9800, byHand: true), older: false), .none)
        XCTAssertEqual(step(&scroll, at(400, of: 9800, byHand: true), loading: true), .none)
        XCTAssertEqual(step(&scroll, at(300, of: 9800, byHand: true)), .loadOlder)
    }

    func testPastTheEndItGoesBackAndAShortChatStaysAtItsTop() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8700, of: 9000, page: 300))
        XCTAssertEqual(step(&scroll, at(8700, of: 9000, page: 375)), .toEnd, "the message box shrank")
        XCTAssertTrue(scroll.isLate)
        XCTAssertEqual(step(&scroll, at(8625, of: 9000, page: 375)), .none)
        XCTAssertFalse(scroll.isLate)
        var short = ChatScroll()
        XCTAssertEqual(step(&short, at(0, of: 200), older: false), .none)
        XCTAssertEqual(step(&short, at(0, of: 200, page: 300), older: false), .none)
        XCTAssertFalse(short.isLate)
    }

    func testALineUpIsReadingAndLessIsTheEnd() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8400, of: 9000))
        _ = step(&scroll, at(8375, of: 9000, byHand: true))
        XCTAssertEqual(step(&scroll, at(8375, of: 9000)), .none)
        XCTAssertFalse(scroll.follows || scroll.atEnd)
        _ = step(&scroll, at(8390, of: 9000, byHand: true))
        XCTAssertEqual(step(&scroll, at(8390, of: 9000)), .toEnd)
    }

    func testBackAtTheEndItFollowsAgain() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8400, of: 9000))
        _ = step(&scroll, at(5000, of: 9000, byHand: true))
        _ = step(&scroll, at(8400, of: 9000, byHand: true))
        XCTAssertEqual(step(&scroll, at(8400, of: 9300)), .toEnd)
        _ = step(&scroll, at(5000, of: 9300, byHand: true))
        scroll.jumpToEnd()
        XCTAssertTrue(scroll.follows)
    }

    /// The status bar and VoiceOver move the list without a finger on it.
    func testMovedUpWithoutAFingerItIsLeftThere() {
        var scroll = ChatScroll()
        _ = step(&scroll, at(8400, of: 9000))
        XCTAssertEqual(step(&scroll, at(7800, of: 9000)), .none)
        XCTAssertTrue(scroll.follows, "one step is the list correcting itself")
        XCTAssertEqual(step(&scroll, at(7800, of: 9000)), .toEnd, "and still there it goes back")
        _ = step(&scroll, at(8400, of: 9000))
        // The rows on the way up are laid out for the first time, so the height changes as well.
        for (above, content) in [(7800, 9000), (7000, 9400), (6000, 9100)] as [(CGFloat, CGFloat)] { XCTAssertEqual(step(&scroll, at(above, of: content)), .none) }
        XCTAssertFalse(scroll.follows)
        XCTAssertEqual(step(&scroll, at(0, of: 9000)), .loadOlder)

        var voiceOver = ChatScroll()
        _ = step(&voiceOver, at(8400, of: 9000))
        var up = at(7800, of: 9000)
        up.assisted = true
        _ = step(&voiceOver, up)
        XCTAssertFalse(voiceOver.follows)
    }

    func testOpenedAtItsTopItIsNotHeldAtTheEnd() {
        var scroll = ChatScroll()
        XCTAssertEqual(step(&scroll, at(0, of: 9000), top: true, older: false), .none)
        XCTAssertFalse(scroll.follows)
        var short = ChatScroll()
        XCTAssertEqual(step(&short, at(0, of: 500), top: true, older: false), .none)
        XCTAssertEqual(step(&short, at(0, of: 500, page: 300), top: true, older: false), .none, "the keyboard does not move it")
    }

    /// The place is corrected only where the list was scrolled to, however late that is.
    @MainActor func testTheCorrectionWaitsForTheScroll() async {
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        list.contentInsetAdjustmentBehavior = .never
        list.contentSize = CGSize(width: 300, height: 9000)
        let driver = ScrollDriver()
        driver.attach(list)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { list.contentOffset.y = 5000 }
        let landed = await driver.landed(below: 0, within: .seconds(5))
        XCTAssertTrue(landed)
        driver.move(by: -28)
        XCTAssertEqual(list.contentOffset.y, 4972)
        let again = await driver.landed(below: 4972, within: .milliseconds(30))
        XCTAssertFalse(again, "nothing scrolled it")
    }

    func testAChatThatDoesNotFillTheScreenLoadsMore() {
        var scroll = ChatScroll()
        XCTAssertEqual(step(&scroll, at(0, of: 200)), .loadOlder)
        XCTAssertTrue(scroll.follows)
        XCTAssertEqual(step(&scroll, at(0, of: 3000)), .toEnd)
    }
}
