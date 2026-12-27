import UIKit
import XCTest

/// The sessions Monos started, in the Sessions tab and the search. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class MonoSessionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String, large: Bool = false) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen]
            + (large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func button(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    private func drag(from: CGFloat, to: CGFloat) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func testTheTabAndItsFilterHaveThem() {
        launch("monoSessions")
        let asks = button("Compare three payment providers, Needs you, started by Atlas, notes-app")
        XCTAssertTrue(asks.waitForExistence(timeout: 8))
        let works = button("Run the browser tests on staging, Working, started by Pixel, storefront")
        XCTAssertTrue(works.exists)
        XCTAssertFalse(button("Fix flaky login test, Working, started by").exists, "the user's own names no Mono")
        shot("mono-sessions")
        app.buttons["Working now"].firstMatch.tap()
        XCTAssertTrue(asks.waitForNonExistence(timeout: 5))
        XCTAssertTrue(works.exists)
        shot("mono-sessions-working")
        works.tap()
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForExistence(timeout: 5))
        shot("mono-session-chat")
    }

    func testAnOpenSessionStaysWhenItLeavesTheList() {
        launch("monoSessionEnds")
        let row = button("Run the browser tests on staging")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 13)
        XCTAssertTrue(app.staticTexts["Run the browser tests on staging"].firstMatch.exists)
        shot("mono-session-left")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(button("Check the links in the help pages").waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
    }

    /// Coming to rest changes the words of the row, not its place.
    func testARowStaysInPlaceWhenItsStateChanges() {
        launch("monoSessionEnds")
        let row = button("Run the browser tests on staging")
        XCTAssertTrue(button("Run the browser tests on staging, Working").waitForExistence(timeout: 5))
        let place = row.frame
        XCTAssertTrue(button("Run the browser tests on staging, Done").waitForExistence(timeout: 12))
        XCTAssertEqual(row.frame, place)
    }

    func testTheSearchFindsThem() {
        launch("monoSessionsSearch")
        XCTAssertTrue(button("Run the browser tests on staging, Working, started by Pixel").waitForExistence(timeout: 8))
        shot("mono-sessions-search")
    }

    func testHomeIsUnchanged() {
        launch("monoSessionsHome")
        XCTAssertTrue(app.staticTexts["Recent sessions"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Running now"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'started by'")).count, 0)
        shot("home-unchanged")
    }

    func testLargeText() {
        launch("monoSessions", large: true)
        XCTAssertTrue(app.staticTexts["Needs you"].firstMatch.waitForExistence(timeout: 8))
        shot("large-mono-sessions")
        for (title, name) in [("Compare three payment providers", "needs-you"), ("Run the browser tests on staging", "working")] {
            let row = button(title)
            // The whole row above the tab bar.
            for _ in 0..<12 where !row.isHittable || row.frame.maxY > app.frame.height * 0.85 { drag(from: 0.7, to: 0.4) }
            shot("large-mono-sessions-\(name)")
            XCTAssertTrue(row.isHittable, title)
        }
    }
}
