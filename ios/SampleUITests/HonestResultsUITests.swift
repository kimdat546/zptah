import XCTest

/// How work on the computer ended, as the phone shows it. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class HonestResultsUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    func testEveryNewStateIsShown() {
        let screens = [
            ("s298", "The move is paused"), ("s299", "Moved to the cloud"), ("s300", "The move failed"), ("s301", "Moving back to"),
            ("s302", "The move was cancelled"), ("s303", "The stop failed"), ("s304", "The stop failed"), ("s305", "Your message was not sent"),
            ("s306", "Control was denied"), ("s307", "The session was not archived"),
            ("s308", "its conversation did not load"), ("s309", "It may still start and cost money"), ("s310", "No session this phone can see"),
            ("s311", "It may start again"), ("s312", "The instance is busy"),
        ]
        for (screen, words) in screens {
            app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen]
            app.launch()
            let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(shown.waitForExistence(timeout: 10), "\(screen): \(words)")
            Thread.sleep(forTimeInterval: 1)
            shot(screen)
        }
    }
}
