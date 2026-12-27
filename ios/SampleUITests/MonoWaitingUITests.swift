import XCTest

/// A Mono the computer says needs you, with nothing to answer: never an empty page, and no approval that is not one.
final class MonoWaitingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen]
        app.launch()
    }

    private func element(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func says(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(words).waitForExistence(timeout: 8), words, file: file, line: line)
    }

    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    func testAUsageLimitThatResumesByItself() {
        launch("mono-limit")
        says("Out of usage")
        says("It goes on by itself then.")
        says("Do not resume")
        XCTAssertFalse(element("Nothing waits here").exists)
        picture("mono-limit")
        app.buttons["Open the chat"].firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 8) || app.textFields.firstMatch.waitForExistence(timeout: 2))
    }

    func testAUsageLimitThatStays() {
        launch("mono-limit-stops")
        says("It does not resume by itself.")
        says("Resume at reset")
        picture("mono-limit-stops")
    }

    func testAWaitThisPhoneCannotSee() {
        launch("mono-unknown")
        says("Nothing to answer here")
        says("Open the chat")
        XCTAssertFalse(element("Nothing waits here").exists)
        picture("mono-unknown")
    }

    func testOutOfUsageThatResumesIsNotAThingThatNeedsYou() {
        launch("home-usage")
        says("Out of usage until")
        XCTAssertFalse(element("needs you").exists)
        picture("home-usage")
    }
}
