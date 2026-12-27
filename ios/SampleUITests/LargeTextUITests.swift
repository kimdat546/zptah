import UIKit
import XCTest

/// Layout at the largest accessibility text size, on the smallest phone (`ZPTAH_IOS_SIM` naming an iPhone SE).
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class LargeTextUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String) {
        app.launchArguments = [
            "-hideSampleTag", "YES", "-screen", screen, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("large-\(name).png"))
    }

    private func button(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    private var box: XCUIElement { app.textViews.matching(NSPredicate(format: "label BEGINSWITH 'Send a follow-up' OR label BEGINSWITH 'Message'")).firstMatch }

    private static let draft = "Please write a short note about the garden party. We start at ten in the morning and end at noon. Please bring extra chairs."

    /// The box stays between the header and the keyboard, with Send in reach.
    private func assertBoxFits() {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        // A hardware keyboard would leave all the room to the box and prove nothing.
        XCTAssertLessThan(keyboard.frame.minY, app.windows.firstMatch.frame.maxY - 150, "the on-screen keyboard is up")
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(box.frame.minY, app.buttons["Back"].firstMatch.frame.maxY, "under the header")
        // Send is beside the words, or under them once the box has its model row: never on them.
        XCTAssertFalse(box.frame.insetBy(dx: 1, dy: 1).intersects(send.frame), "the words and Send are apart")
        XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY + 1, "the last line is above the keyboard")
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1, "Send is above the keyboard")
        XCTAssertTrue(send.isHittable)
    }

    func testALongDraftStaysInItsBox() {
        launch("chat")
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        app.typeText(Self.draft)
        assertBoxFits()
        shot("draft")
    }

    func testAQuoteAddedToTheChatKeepsSend() {
        launch("selection")
        let words = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Phiên'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        // A press and hold: at this size a double tap selects the word without opening the menu.
        words.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.12)).press(forDuration: 1.2)
        let add = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Add to chat'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Can you explain this?")
        assertBoxFits()
        shot("quote")
    }

    /// With files the box has its row of chips above and its buttons below.
    func testADraftWithAPhotoStaysUnderTheHeader() {
        launch("s08")
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        app.typeText(" " + Self.draft)
        assertBoxFits()
        shot("photo-draft")
        let photo = app.buttons["Remove checkout.png"].firstMatch
        XCTAssertGreaterThanOrEqual(photo.frame.minY, app.buttons["Back"].firstMatch.frame.maxY, "the photo is under the header")
        XCTAssertLessThanOrEqual(photo.frame.maxY, box.frame.minY + 1, "and above the words")
    }

    /// The gap between two mascots shows the card under them, not one drawing running into the next.
    func testTheMascotsStayInTheirSlots() throws {
        launch("s41")
        let mascots = ["invader", "ghost", "robot", "cat", "skull", "crab", "mushroom", "rocket", "dino", "frog"]
        XCTAssertTrue(app.buttons["dino"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        let screen = app.windows.firstMatch.frame
        let shown = mascots.map { app.buttons[$0].firstMatch }.filter { $0.exists && screen.contains($0.frame) }.map(\.frame).sorted { $0.minX < $1.minX }
        XCTAssertGreaterThan(shown.count, 2)
        shot("mascots")
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / screen.width
        for (left, right) in zip(shown, shown.dropFirst()) where right.minX - left.maxX > 1 {
            let x = (left.maxX + right.minX) / 2
            let ground = try color(image, at: CGPoint(x: x, y: left.minY - 5), scale: scale)
            for y in stride(from: left.minY + 2, to: left.maxY - 2, by: 2) {
                XCTAssertEqual(try color(image, at: CGPoint(x: x, y: y), scale: scale), ground, "a drawing at \(x), \(y)")
            }
        }
    }

    private func color(_ image: CGImage, at point: CGPoint, scale: CGFloat) throws -> [UInt8] {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: Int(point.x * scale), y: Int(point.y * scale), width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes
    }

    func testTheVaultsIntroductionScrollsAwayWithTheRows() {
        launch("s80")
        let intro = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Secrets every Mono'")).firstMatch
        let search = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Search by name'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(intro.frame.minY, search.frame.maxY, "in the list, under the field that stays")
        shot("vault")
        let field = search.frame
        app.swipeUp()
        XCTAssertEqual(search.frame, field)
        let screen = app.windows.firstMatch.frame
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Staging' OR label CONTAINS 'example'")).allElementsBoundByIndex
        XCTAssertTrue(rows.contains { $0.frame.minY >= field.maxY && $0.frame.maxY <= screen.maxY }, "a whole row is on screen")
        shot("vault-scrolled")
    }

    func testAPendingDeviceHasItsNameInFull() {
        launch("s79")
        let pill = app.staticTexts["Wants access"].firstMatch
        XCTAssertTrue(app.buttons["Deny"].firstMatch.waitForExistence(timeout: 10))
        shot("devices")
        // The card reads as its parts; the name is the text above the pill.
        let above = app.staticTexts.allElementsBoundByIndex.filter { $0.frame.maxY <= pill.frame.minY && $0.frame.minY > 80 }
        XCTAssertTrue(above.contains { $0.frame.width > 150 }, "the name has the width of the card")
    }

    func testDescriptionsOfCommandsAreNotCut() {
        launch("s32")
        let side = button("Side question")
        XCTAssertTrue(side.waitForExistence(timeout: 10))
        shot("commands")
        // Cut at one line of title and two of description, the row is under 200 points high.
        XCTAssertGreaterThan(side.frame.height, 250)
    }

    /// The Inbox's request is the one its chat holds, so its page offers answers and does not say it is answered.
    func testARequestOfTheInboxStillWaitsOnItsPage() {
        launch("inbox")
        let request = button("Edit 1 file")
        XCTAssertTrue(request.waitForExistence(timeout: 10))
        request.tap()
        XCTAssertTrue(app.buttons["Allow once"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        shot("approval")
        XCTAssertTrue(app.staticTexts["Needs your approval"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'answered it'")).firstMatch.exists)
    }
}
