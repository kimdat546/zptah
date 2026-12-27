import UIKit
import XCTest

/// The sliding highlight of the tab bar, the header that collapses, and what a tap and a scroll do to a row.
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves a picture of each step.
final class PolishUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ screen: String, _ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-measure", "YES", "-screen", screen] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func taps(_ kind: String) -> Int {
        let label = app.descendants(matching: .any).matching(identifier: "measure").firstMatch.label
        let values = (try? JSONSerialization.jsonObject(with: Data(label.utf8))) as? [String: Double]
        return Int(values?["haptic-\(kind)"] ?? -1)
    }

    private func tab(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private var compact: XCUIElement { app.descendants(matching: .any).matching(identifier: "compact-title").firstMatch }
    private var floating: XCUIElement { app.descendants(matching: .any).matching(identifier: "floating-filters").firstMatch }
    private var computer: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Computer:")).firstMatch }

    private func drag(from: CGFloat, to: CGFloat) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// How light the glass is beside the label of a tab: the highlight darkens it.
    private func light(at element: XCUIElement) -> CGFloat {
        let image = XCUIScreen.main.screenshot().image
        let frame = element.frame
        let point = CGPoint(x: (frame.minX + 12) * image.scale, y: frame.midY * image.scale)
        guard let pixel = image.cgImage?.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))) else { return -1 }
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGFloat(Int(rgba[0]) + Int(rgba[1]) + Int(rgba[2])) / 3
    }

    private func assertHighlight(on name: String, file: StaticString = #filePath, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(tab(name).isSelected, "\(name) is the open tab", file: file, line: line)
        let values = ["Home", "Sessions", "Inbox", "Settings"].map { ($0, light(at: tab($0))) }
        let darkest = values.min { $0.1 < $1.1 }
        XCTAssertEqual(darkest?.0, name, "the highlight is under \(name): \(values)", file: file, line: line)
    }

    func testQuickTapsLeaveTheHighlightOnTheLastTab() {
        launch("home")
        XCTAssertTrue(tab("Sessions").waitForExistence(timeout: 5))
        assertHighlight(on: "Home")
        XCTAssertEqual(taps("tabChange"), 0)
        for name in ["Sessions", "Settings", "Home", "Settings", "Inbox"] { tab(name).tap() }
        assertHighlight(on: "Inbox")
        shot("polish-tabs-inbox")
        XCTAssertEqual(taps("tabChange"), 5, "one for each change")
        tab("Inbox").tap()
        XCTAssertEqual(taps("tabChange"), 5, "none for the tab that is open")
        tab("Home").tap()
        assertHighlight(on: "Home")
    }

    func testTheHeaderCollapsesAndComesBack() {
        launch("sessions")
        XCTAssertTrue(app.buttons["Working now"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(computer.exists)
        XCTAssertFalse(compact.exists)
        shot("polish-header-top")
        app.swipeUp()
        XCTAssertTrue(compact.waitForExistence(timeout: 3), "only the small title stays")
        XCTAssertFalse(computer.exists)
        XCTAssertFalse(floating.exists)
        shot("polish-header-compact")
        // A short way back up: the header and the filters, over the list.
        drag(from: 0.45, to: 0.57)
        XCTAssertTrue(floating.waitForExistence(timeout: 3))
        XCTAssertTrue(computer.exists)
        shot("polish-header-revealed")
        floating.buttons["Working now"].tap()
        XCTAssertTrue(app.buttons["Working now"].firstMatch.isSelected, "a floating filter filters")
        XCTAssertTrue(compact.waitForNonExistence(timeout: 3), "the shorter list is at its top")
        app.buttons["Working now"].firstMatch.tap()
        app.swipeUp()
        XCTAssertTrue(compact.waitForExistence(timeout: 3))
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(compact.waitForNonExistence(timeout: 5))
        XCTAssertTrue(computer.exists)
        XCTAssertFalse(floating.exists, "at the top the filters are the ones in the list")
    }

    func testTheOpenTabTappedAgainBringsTheWholeHeaderBack() {
        launch("home")
        XCTAssertTrue(computer.waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(compact.waitForExistence(timeout: 3))
        shot("polish-home-compact")
        tab("Home").tap()
        XCTAssertTrue(compact.waitForNonExistence(timeout: 3))
        XCTAssertTrue(computer.exists)
    }

    func testAShortListAndPullToRefreshKeepTheHeader() {
        launch("inbox", "-scenario", "empty")
        XCTAssertTrue(computer.waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertFalse(compact.waitForExistence(timeout: 1))
        app.swipeDown()
        XCTAssertFalse(compact.waitForExistence(timeout: 1))
        XCTAssertTrue(computer.exists)
    }

    func testAScrollThatStartsOnARowOpensNothing() {
        launch("s195")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Import old orders")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeUp()
        XCTAssertFalse(app.buttons["Back"].waitForExistence(timeout: 1), "nothing opened")
        XCTAssertTrue(tab("Sessions").isSelected)
        shot("polish-row-after-scroll")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        row.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Close the sheet"].waitForExistence(timeout: 3), "holding still offers every action")
    }

    func testSendingAMessageTapsOnce() {
        launch("chat")
        let box = app.textViews.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        XCTAssertEqual(taps("send"), 0)
        box.tap()
        box.typeText("Thanks")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["You: Thanks"].waitForExistence(timeout: 5))
        XCTAssertEqual(taps("send"), 1)
        XCTAssertEqual(taps("tabChange"), 0)
    }

    func testLargeTextAndLandscapeKeepTheHeaderAndItsFilters() {
        launch("s195", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(computer.waitForExistence(timeout: 5))
        for turn in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = turn
            Thread.sleep(forTimeInterval: 1)
            app.swipeUp()
            XCTAssertTrue(compact.waitForExistence(timeout: 3))
            shot("polish-large-compact-\(turn.rawValue)")
            drag(from: 0.4, to: 0.65)
            XCTAssertTrue(floating.waitForExistence(timeout: 3))
            shot("polish-large-revealed-\(turn.rawValue)")
            XCTAssertTrue(floating.buttons["All"].isHittable)
            for _ in 0..<4 where compact.exists || floating.exists { app.swipeDown(velocity: .fast) }
        }
    }
}
