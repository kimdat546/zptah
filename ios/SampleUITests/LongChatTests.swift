import UIKit
import XCTest

/// A long chat whose turns arrive after the page is on screen, with earlier pages to load, opened from Home.
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class LongChatTests: XCTestCase {
    func testAnEarlierPageThatFailsHasRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-hideSampleTag", "YES", "-longChat", "YES", "-screen", "chat", "-olderAfter", "100", "-readsFail", "older"]
        app.launch()
        let retry = app.buttons["Retry loading earlier messages"].firstMatch
        for _ in 0..<25 where !retry.exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "the failure has a way on")
        for _ in 0..<5 where !retry.isHittable { app.swipeDown() }
        if let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("older-failed.png"))
        }
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        for _ in 0..<12 where app.staticTexts["Loading earlier messages"].exists { app.swipeDown() }
        XCTAssertFalse(retry.exists, "the page came")
    }

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// The first turns come `items` ms after the page is on screen, a page of earlier ones after `older` ms.
    private func launch(_ kind: String, items: Int = 300, older: Int = 300) {
        app.launchArguments = ["-hideSampleTag", "YES", "-longChat", "YES", "-itemsAfter", "\(items)", "-olderAfter", "\(older)", "-longKind", kind]
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private var end: XCUIElement { app.staticTexts["End of answer 100."].firstMatch }
    private var jump: XCUIElement { app.buttons["Go to the latest message"].firstMatch }
    private var field: XCUIElement { app.textViews.firstMatch }
    private func words(_ start: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    private func open() {
        let pixel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel'")).firstMatch
        XCTAssertTrue(pixel.waitForExistence(timeout: 10))
        pixel.tap()
    }

    /// Between the header and the message box.
    private func isRead(_ element: XCUIElement) -> Bool { element.exists && element.frame.minY > 90 && element.frame.maxY < field.frame.minY + 1 }

    /// The last message with these words ends right above the message box. From one snapshot: the text may be growing.
    private func endsWith(_ start: String) -> Bool {
        guard let root = try? app.snapshot() else { return false }
        var found: CGFloat = 0, box: CGFloat = 0
        func walk(_ element: any XCUIElementSnapshot) {
            if element.elementType == .textView { box = element.frame.minY }
            if element.elementType == .staticText, element.label.hasPrefix(start) { found = max(found, element.frame.maxY) }
            element.children.forEach(walk)
        }
        walk(root)
        return box - found > -5 && box - found < 90
    }

    /// A tap on the clock takes a list to its top.
    private func tapTheClock() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.02)).tap() }

    /// Opened from Home more than once: at its end each time, and still there after earlier messages could have come.
    private func opensAtItsEnd(_ kind: String, items: Int = 300, older: Int = 300, last: String = "End of answer 100") {
        launch(kind, items: items, older: older)
        for time in 1...3 {
            open()
            XCTAssertTrue(words(last).waitForExistence(timeout: 10), "the last message, time \(time)")
            for look in 0..<2 {
                Thread.sleep(forTimeInterval: 0.8)
                shot("long-\(kind)-\(older)-\(time)-\(look)")
                // A line that was just written is below the end for a frame or two before the list follows it.
                let atEnd = endsWith(last) || { Thread.sleep(forTimeInterval: 0.05); return endsWith(last) }()
                XCTAssertTrue(atEnd, "the end is on screen, time \(time), look \(look)")
                XCTAssertFalse(jump.exists, "no button at the end, time \(time), look \(look)")
            }
            app.buttons["Back"].tap()
        }
    }

    func testOpensAtItsEnd() { opensAtItsEnd("") }
    func testOpensAtItsEndWithASlowEarlierPage() { opensAtItsEnd("", items: 900, older: 1200) }
    func testOpensAtItsEndWithVeryTallMessages() { opensAtItsEnd("tall") }
    func testOpensAtItsEndWhenTheMessagesComeInTwoParts() { opensAtItsEnd("twice") }
    func testOpensAtItsEndWhilePicturesLoad() { opensAtItsEnd("photos") }
    func testOpensAtItsEndWhileAnAnswerIsWritten() { opensAtItsEnd("live", last: "Writing. ") }

    /// Earlier messages come only once the user goes up, and what is read stays where it is.
    private func earlierMessagesLeaveThePlace(_ kind: String) {
        // Long enough that the page is not put in while the place before it is being read, about 2 s after the tap.
        launch(kind, older: 3500)
        open()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(jump.exists)
        tapTheClock()
        let first = words("You: Question 61.")
        XCTAssertTrue(first.waitForExistence(timeout: 5), "no earlier message was loaded before")
        XCTAssertTrue(jump.exists, "the way back to the end")
        Thread.sleep(forTimeInterval: 0.7)
        let place = first.frame.minY
        shot("earlier-\(kind)-before")
        XCTAssertTrue(app.staticTexts["End of answer 60."].firstMatch.waitForExistence(timeout: 5), "the page before")
        Thread.sleep(forTimeInterval: 0.5)
        shot("earlier-\(kind)-after")
        XCTAssertEqual(first.frame.minY, place, accuracy: 3)
        app.swipeDown()
        Thread.sleep(forTimeInterval: 1)
        shot("earlier-\(kind)-up")
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        XCTAssertTrue(isRead(end))
    }

    func testEarlierMessagesLeaveThePlace() { earlierMessagesLeaveThePlace("") }
    func testEarlierMessagesLeaveThePlaceWhilePicturesLoad() { earlierMessagesLeaveThePlace("photos") }
    func testEarlierMessagesLeaveThePlaceBetweenVeryTallOnes() { earlierMessagesLeaveThePlace("tall") }

    /// New messages are followed at the end only, also over the keyboard.
    func testNewMessagesAreFollowedAtTheEndOnly() {
        launch("")
        open()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("follow-keyboard")
        XCTAssertTrue(isRead(end), "the end is above the keyboard")
        field.typeText("Thanks")
        app.buttons["Send"].tap()
        let reply = words("This is a sample reply.")
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(isRead(reply), "the reply is followed")
        XCTAssertFalse(jump.exists)

        app.swipeDown(velocity: .slow)
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        app.buttons["Back"].tap()
    }

    /// Sending goes to the end from wherever the chat is read, also without files.
    func testSendingGoesToTheEnd() {
        launch("")
        open()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("Thanks")
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "reading further up")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5), "at the end")
        let reply = words("This is a sample reply.")
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(isRead(reply), "and what comes next is followed")
        XCTAssertFalse(jump.exists)
    }

    func testAnAnswerBeingWrittenDoesNotPullTheUserBack() {
        launch("live")
        open()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(jump.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
        let before = XCUIScreen.main.screenshot().image.cgImage?.cropping(to: CGRect(x: 0, y: 500, width: 900, height: 1200)).flatMap { UIImage(cgImage: $0).pngData() }
        Thread.sleep(forTimeInterval: 1)
        let after = XCUIScreen.main.screenshot().image.cgImage?.cropping(to: CGRect(x: 0, y: 500, width: 900, height: 1200)).flatMap { UIImage(cgImage: $0).pngData() }
        shot("live-away")
        XCTAssertEqual(before, after, "what is read does not move")
        XCTAssertTrue(jump.exists)
    }

    /// The actions of a message are brought on screen, although the list is held at its end.
    func testTheActionsOfAMessageStayOnScreen() {
        launch("twice")
        open()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        end.press(forDuration: 1)
        let copy = app.buttons["Copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        shot("actions")
        XCTAssertTrue(copy.isHittable)
        copy.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(endsWith("End of answer 100"))
    }
}
