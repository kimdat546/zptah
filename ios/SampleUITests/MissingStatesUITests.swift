import XCTest

/// What the pages say while they read, when a read failed, and when this phone may not do something.
final class MissingStatesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String, _ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen] + arguments
        app.launch()
    }

    private func text(_ words: String) -> XCUIElement { app.staticTexts[words].firstMatch }

    private func says(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 8), words, file: file, line: line)
    }

    private func retry(_ label: String = "Try again") {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), "there is a way on")
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 8), "and it works")
    }

    func testChangesThatDidNotLoadAreNotNoChanges() {
        launch("diff", "-readsFail", "changes")
        says("Could not load the changes")
        XCTAssertFalse(text("No longer changed").exists)
        XCTAssertFalse(text("This may be out of date").exists, "nothing old is shown, so the failure is said once")
        retry()
        says("Wrap lines")
        launch("diff", "-readsHang", "changes")
        says("Waiting for Studio Mac")
        XCTAssertFalse(text("No longer changed").exists)
    }

    func testEveryPageThatFailsHasAWayOn() {
        for (screen, read, shown) in [
            ("image", "file", "Fit"), ("html", "file", "Images"), ("document", "document", "What is new"), ("devices", "devices", "Confirmed"),
            ("update", "update", "Current version"), ("defaultModel", "models", "Computer default"), ("cloudSettings", "cloud", "Docker accounts"), ("cloudDefaults", "cloud", "Machine type"),
        ] {
            launch(screen, "-readsFail", read)
            retry()
            says(shown)
        }
    }

    func testListsSayThatTheyFailed() {
        launch("computers", "-readsFail", "computers")
        says("Could not load your computers")
        retry()
        says("build-box")
        launch("inboxFailed")
        says("Could not load your Inbox")
        XCTAssertFalse(text("You're all caught up").exists)
        launch("inboxSaved")
        says("Nothing was waiting")
        launch("computerSettings", "-readsFail", "summary")
        says("Not read")
        retry("Retry")
        says("2 of 3")
        launch("s46", "-readsFail", "board")
        says("Could not load the tasks")
        retry()
        launch("boardStale", "-readsFail", "board")
        says("This may be out of date")
        retry("Retry")
    }

    func testGitAsksForControl() {
        launch("changes", "-scenario", "readOnly")
        says("Ask Studio Mac for Control to stage, commit and push.")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'This phone can only read'")).firstMatch.tap()
        says("Confirm on Studio Mac")
    }

    func testBlockedByIOSIsExplained() {
        launch("stayBlocked")
        says("iOS blocks location for zptah")
        XCTAssertEqual(app.switches.firstMatch.value as? String, "0", "it does not run, so it does not look on")
        launch("alertsBlocked")
        says("Notifications are blocked")
    }

    func testALostActionIsNotCalledFailed() {
        launch("s42", "-answers", "lost")
        let run = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Run'")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 8))
        for _ in 0..<4 where !run.isHittable { app.swipeUp() }
        run.tap()
        says("Not known whether it ran")
    }

    func testAFileBeingReadShowsAndCanBeGivenUp() {
        launch("readingPhoto")
        says("Reading the file")
        retry("Stop reading")
    }
}
