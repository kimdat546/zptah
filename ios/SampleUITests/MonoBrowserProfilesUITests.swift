import XCTest

/// A Mono that may use several browser profiles: tick, move the default, and an older computer with one choice.
final class MonoBrowserProfilesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String, _ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen] + arguments
        app.launch()
    }

    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func row(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: "profile/\(id)").firstMatch }

    private func reaches(_ element: XCUIElement, _ predicate: String, file: StaticString = #filePath, line: UInt = #line) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 8), .completed, predicate, file: file, line: line)
    }

    func testTickingProfilesAndMovingTheDefault() {
        launch("mono-profiles")
        reaches(row("pixel"), "label CONTAINS 'Default' AND selected == true")
        reaches(row("support"), "selected == false")
        picture("mono-profiles")

        row("support").tap()
        reaches(row("support"), "selected == true")

        app.buttons["Make Shop testing the default"].tap()
        reaches(row("shop"), "label CONTAINS 'Default'")
        XCTAssertFalse(row("pixel").label.contains("Default"))

        row("shop").tap()
        app.buttons["Use Pixel only instead"].firstMatch.tap()
        reaches(row("shop"), "selected == false")
        reaches(row("pixel"), "label CONTAINS 'Default'")
        picture("mono-profiles-moved")

        launch("mono-profiles-missing")
        let remove = app.buttons["Remove Missing profile old-profile"]
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        picture("mono-profiles-missing")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 8))

        // An older computer: one choice, as before.
        launch("s50")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Browser profile, '")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(row("pixel").exists)
        picture("mono-profiles-old-computer")
    }
}
