import XCTest

/// A video named in a chat is tapped and plays. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class MediaUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func launch(_ more: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", "media"] + more
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func link(_ name: String) -> XCUIElement { app.links.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }
    private func words(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    private func open(_ name: String) {
        XCTAssertTrue(link(name).waitForExistence(timeout: 10), name)
        link(name).tap()
    }

    func testTheLinkOpensTheVideo() {
        launch()
        XCTAssertTrue(link("demo.mp4").waitForExistence(timeout: 10))
        shot("media-chat")
        open("demo.mp4")
        XCTAssertTrue(app.buttons["Share or save"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Share or save this video"].exists)
        Thread.sleep(forTimeInterval: 1)
        shot("media-video")
        // The system's controls, which have the full screen button.
        app.otherElements["Video player, demo.mp4"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.5)
        shot("media-controls")
    }

    func testDownloadOnMobileDataCanBeCancelled() {
        launch("-mobileData", "YES")
        open("long take.mp4")
        XCTAssertTrue(words("Using mobile data: 25.0 MB").waitForExistence(timeout: 10))
        shot("media-downloading")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Download again"].waitForExistence(timeout: 5))
        shot("media-cancelled")
    }

    func testTooLargeAndWebM() {
        launch()
        open("huge.mov")
        XCTAssertTrue(words("Too large for the phone").waitForExistence(timeout: 10))
        shot("media-too-large")
        app.buttons["Back"].tap()
        open("clip.webm")
        XCTAssertTrue(words("Cannot play here").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share or save"].exists)
        shot("media-webm")
    }

    func testARecording() {
        launch()
        open("voice note.wav")
        XCTAssertTrue(app.buttons["Share or save this recording"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        shot("media-audio")
    }
}
