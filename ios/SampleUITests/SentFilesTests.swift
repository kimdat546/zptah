import XCTest

/// The files of the user's own messages in a chat. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class SentFilesTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func launch(_ screen: String, _ more: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen] + more
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    private func words(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    /// On the right, directly above the words.
    private func belongs(_ files: XCUIElement, to text: XCUIElement, line: UInt = #line) {
        XCTAssertEqual(files.frame.maxX, app.frame.width - 16, accuracy: 2, line: line)
        // The label is as large as the words; the bubble around them has 9.5 more, and 6 between.
        XCTAssertLessThan(abs(text.frame.minY - files.frame.maxY), 24, line: line)
        XCTAssertLessThan(files.frame.minY, text.frame.minY, line: line)
    }

    func testPicturesFilesAndUnknownOnesStandOnTheRight() {
        launch("sent")
        let picture = button("picture, cut.jpg"), log = button("error.log"), unknown = button("2 attachments")
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("sent")
        belongs(picture, to: words("The button is cut off here"))
        belongs(log, to: words("And the log"))
        if !unknown.isHittable { app.swipeDown() }
        XCTAssertEqual(unknown.frame.maxX, app.frame.width - 16, accuracy: 2)
        shot("sent-top")
        unknown.tap()
        XCTAssertTrue(app.alerts["See it on Studio Mac"].waitForExistence(timeout: 5))
        shot("sent-note")
        app.alerts.buttons["OK"].tap()
        picture.tap()
        XCTAssertTrue(app.buttons["Close the preview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["cut.jpg"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove this picture"].exists)
        Thread.sleep(forTimeInterval: 0.5)
        shot("sent-preview")
        app.buttons["Close the preview"].tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
    }

    func testSeveralPicturesAndAPictureWithoutWords() {
        launch("sentGrid")
        let last = button("picture 4 of 4")
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("sent-grid")
        XCTAssertEqual(button("picture 2 of 4").frame.maxX, app.frame.width - 16, accuracy: 2)
        XCTAssertEqual(button("picture, wide.jpg").frame.maxX, app.frame.width - 16, accuracy: 2)
        belongs(button("notes.pdf"), to: words("Three sizes"))
        button("picture 1 of 4").tap()
        let title = app.staticTexts["preview-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "g1.jpg")
        app.swipeLeft()
        expectation(for: NSPredicate(format: "label == 'g2.jpg'"), evaluatedWith: title)
        waitForExpectations(timeout: 5)
    }

    func testLargeText() {
        launch("sent", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL")
        XCTAssertTrue(button("error.log").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("sent-large-text")
        XCTAssertEqual(button("error.log").frame.maxX, app.frame.width - 16, accuracy: 2)
    }

    private var jump: XCUIElement { app.buttons["Go to the latest message"].firstMatch }

    func testSendingIsSeenAtOnceAndTheChatStaysAtItsEnd() {
        launch("sentSending")
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Send"].tap()
        let sending = app.staticTexts["Sending"].firstMatch
        XCTAssertTrue(sending.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 1)
        shot("sent-sending")
        XCTAssertEqual(app.staticTexts.matching(identifier: "Sending").count, 1, "said once")
        let picture = button("picture, now.jpg")
        XCTAssertTrue(picture.exists)
        belongs(picture, to: words("Look at this"))
        XCTAssertLessThan(sending.frame.maxY, app.textViews.firstMatch.frame.minY, "above the message box")
        XCTAssertFalse(jump.exists)
        let reply = words("This is a sample reply.")
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("sent-arrived")
        XCTAssertFalse(sending.exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'now.jpg'")).count, 1, "on its message only")
        XCTAssertLessThan(reply.frame.maxY, app.textViews.firstMatch.frame.minY + 1, "the end is on screen")
        XCTAssertFalse(jump.exists)
        let place = reply.frame.minY
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(reply.frame.minY, place, accuracy: 1, "nothing moves later")
    }

    func testARefusedPictureStaysWithItsRetry() {
        launch("sentFailed")
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Send"].tap()
        let retry = button("Tap to try again")
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("sent-failed")
        belongs(button("picture, now.jpg"), to: words("Look at this"))
        retry.tap()
        XCTAssertTrue(words("This is a sample reply.").waitForExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(button("picture, now.jpg").exists)
    }
}
