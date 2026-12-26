import XCTest

/// The messages waiting on the computer. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class MessageQueueUITests: XCTestCase {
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
    private var row: XCUIElement { app.buttons["waiting-messages"] }

    /// The last message is above the row, the row above the box, and all of it above the keyboard.
    private func stands(line: UInt = #line) {
        let last = words("I am on the second failure now"), box = app.textViews.firstMatch
        XCTAssertTrue(last.isHittable, "the last message is seen", line: line)
        XCTAssertLessThanOrEqual(last.frame.maxY, row.frame.minY + 1, line: line)
        XCTAssertLessThanOrEqual(row.frame.maxY, box.frame.minY + 1, line: line)
        if app.keyboards.firstMatch.exists { XCTAssertLessThanOrEqual(box.frame.maxY, app.keyboards.firstMatch.frame.minY + 1, line: line) }
    }

    func testTheRowLeavesTheLastMessageAndTheBoxInSight() {
        launch("queue")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label, "2 messages waiting")
        Thread.sleep(forTimeInterval: 1)
        stands()
        shot("queue")
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        stands()
        shot("queue-keyboard")
    }

    func testTheListEditsAndDeletes() {
        launch("queueList")
        XCTAssertTrue(words("Also update the changelog").waitForExistence(timeout: 10))
        XCTAssertTrue(words("checkout.png").exists)
        shot("queue-list")
        app.buttons["queue-Edit-q1"].tap()
        let box = app.textViews["Waiting message"].exists ? app.textViews["Waiting message"] : app.textFields["Waiting message"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.typeText(" today")
        shot("queue-edit")
        app.buttons["Save"].tap()
        XCTAssertTrue(words("Also update the changelog today").waitForExistence(timeout: 5))
        app.buttons["queue-Delete-q1"].tap()
        XCTAssertTrue(words("Also update the changelog today").waitForNonExistence(timeout: 5))
    }

    func testAnEditOfAChangedMessageIsKeptAndShowsWhatItSaysNow() {
        launch("queueEdit", "-queueOutcome", "changed")
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10))
        app.buttons["Save"].tap()
        XCTAssertTrue(words("Now on Studio Mac").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Replace"].waitForExistence(timeout: 5))
        XCTAssertTrue(words("Changed on the computer: also run the linter").isHittable, "nothing covers what it says now")
        shot("queue-changed")
        app.buttons["Replace"].tap()
        XCTAssertTrue(app.buttons["queue-Edit-q1"].waitForExistence(timeout: 5))
    }

    func testAPhoneThatMayOnlyReadSeesWhyItCannotChange() {
        launch("queueReadOnly")
        XCTAssertTrue(words("This phone can only read").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["queue-Edit-q1"].exists)
        XCTAssertFalse(app.buttons["queue-Delete-q1"].exists)
        XCTAssertFalse(app.buttons["queue-Send now-q1"].exists)
        shot("queue-read-only")
    }

    func testAFailedMessageOffersRetryAndDiscardAtTheLargestSize() {
        launch("queueMono", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["queue-Retry-m1"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["queue-Discard-m1"].exists)
        XCTAssertTrue(app.buttons["queue-Retry-m1"].isHittable)
        XCTAssertFalse(app.buttons["queue-Edit-m1"].exists)
        shot("queue-failed-large")
    }
}
