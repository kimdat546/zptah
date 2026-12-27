import UIKit
import XCTest

/// Faults found by trying the sample app: the swipe from the edge, rows that moved under the finger, a name cut
/// without a word, and words too faint to read.
final class FaultsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES"] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func button(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// Taps once the element has stopped moving: a sheet or a page may still be on its way.
    private func tapAtRest(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        rest(element)
        element.tap()
    }

    private func rest(_ element: XCUIElement) {
        var last = CGRect.null
        let still = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            defer { last = element.frame }
            return element.frame == last
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [still], timeout: 5), .completed)
    }

    private func drag(from: CGPoint, to: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)))
    }

    private func swipeFromTheEdge(at y: CGFloat? = nil, from x: CGFloat = 2) {
        let y = y ?? app.frame.midY
        drag(from: CGPoint(x: x, y: y), to: CGPoint(x: app.frame.width - 20, y: y))
    }

    // MARK: Swipe back

    func testSwipeGoesBackFromAChat() {
        launch()
        tapAtRest(button("Atlas, "))
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        rest(back)
        // From the middle of the page it stays: only the edge leaves.
        swipeFromTheEdge(from: 150)
        XCTAssertFalse(back.waitForNonExistence(timeout: 2))
        // Let go early, the swipe is called off and the chat still takes the next one.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 9, dy: app.frame.midY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 90, dy: app.frame.midY)), withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertFalse(back.waitForNonExistence(timeout: 2), "called off")
        // And after a page on top of it was left the same way.
        app.buttons["Details"].firstMatch.tap()
        let details = app.buttons["Details"].firstMatch
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        rest(back)
        swipeFromTheEdge(from: 9)
        XCTAssertTrue(details.waitForExistence(timeout: 5), "back in the chat")
        rest(back)
        swipeFromTheEdge(from: 9)
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), "the chat is left")
        XCTAssertTrue(button("Atlas, ").isHittable)
    }

    func testSwipeGoesBackFromASession() {
        launch()
        tapAtRest(button("Fix flaky login test, "))
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        rest(back)
        swipeFromTheEdge(from: 9)
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), "the session is left")
        XCTAssertTrue(button("Fix flaky login test, ").isHittable)
    }

    func testSwipeGoesBackFromUsage() {
        launch("-screen", "settings")
        tapAtRest(button("Accounts and usage"))
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        rest(back)
        swipeFromTheEdge(from: 9)
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), "Usage is left")
        XCTAssertTrue(button("Accounts and usage").isHittable)
    }

    func testSwipeDoesNotThrowAwayWhatWasTyped() {
        launch("-screen", "settings")
        tapAtRest(button("Vault"))
        tapAtRest(app.buttons["Add an entry"].firstMatch)
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        rest(name)
        // With nothing typed the swipe leaves.
        swipeFromTheEdge(from: 9)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        tapAtRest(app.buttons["Add an entry"].firstMatch)
        tapAtRest(name)
        name.typeText("kept")
        swipeFromTheEdge(at: 200, from: 9)
        XCTAssertFalse(name.waitForNonExistence(timeout: 2), "the form is guarded")
        XCTAssertEqual(name.value as? String, "kept")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave without saving?"].waitForExistence(timeout: 5))
    }

    /// The edge takes only a swipe to the right: the chat still scrolls up and down there, and a block of code still
    /// scrolls sideways.
    func testScrollingIsLeftAloneByTheSwipe() {
        launch("-screen", "wideCode")
        let code = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'let first'")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        rest(code)
        let start = code.frame
        drag(from: CGPoint(x: app.frame.width - 40, y: start.midY), to: CGPoint(x: 60, y: start.midY))
        XCTAssertLessThan(code.frame.minX, start.minX - 50, "the code moved sideways")
        rest(code)
        swipeFromTheEdge(at: code.frame.midY)
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForNonExistence(timeout: 5), "over scrolled code too the edge goes back")
        app.terminate()
        app.launch()
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        rest(code)
        let y = code.frame.minY
        drag(from: CGPoint(x: 5, y: app.frame.height * 0.7), to: CGPoint(x: 6, y: app.frame.height * 0.55))
        rest(code)
        XCTAssertLessThan(code.frame.minY, y - 50, "the chat scrolled from the edge")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists)
    }

    // MARK: Models

    func testASecondTapOnAModelChoosesNoAccount() {
        launch("-screen", "s41")
        tapAtRest(button("Model"))
        let opus = button("Opus 5.6")
        XCTAssertTrue(opus.waitForExistence(timeout: 5))
        rest(opus)
        let place = opus.frame
        XCTAssertFalse(button("Personal").exists)
        let finger = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY))
        finger.tap()
        XCTAssertTrue(button("Personal").waitForExistence(timeout: 5))
        XCTAssertEqual(opus.frame, place, "the model stayed under the finger")
        finger.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(button("Account").waitForExistence(timeout: 5))
        XCTAssertTrue(button("Account").label.contains("Work"), button("Account").label)
    }

    // MARK: The name of a Mono

    func testANameThatIsTooLongIsKeptAndSaid() {
        launch()
        tapAtRest(app.buttons["New Mono"].firstMatch)
        let name = app.textFields["Name your Mono"].firstMatch
        tapAtRest(name)
        let typed = "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890abcdefghij"
        name.typeText(typed)
        XCTAssertEqual(name.value as? String, typed)
        XCTAssertTrue(app.staticTexts["Too long: 46 of 40 characters. Shorten it to save."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Create Mono"].isEnabled)
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        XCTAssertTrue(app.buttons["Create Mono"].isEnabled)
    }

    func testRenamingHasTheSameRule() {
        launch("-screen", "s49")
        tapAtRest(button("Name, "))
        let name = app.textFields["Name your Mono"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        rest(name)
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let added = String(repeating: "x", count: 40)
        name.typeText(added)
        XCTAssertTrue((name.value as? String)?.hasSuffix(added) == true, "nothing is cut")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Too long: '")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled)
    }

    // MARK: Contrast

    func testTheAttachmentChoicesCanBeReadOverALongMessage() {
        launch("-screen", "chat", "-longChat", "YES", "-longKind", "tall")
        tapAtRest(app.buttons["Add"].firstMatch)
        for title in ["Photo library", "Choose a file"] {
            let choice = button(title)
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            rest(choice)
            XCTAssertGreaterThanOrEqual(contrast(choice), 4.5, title)
        }
        shot("add-choices")
        XCTAssertFalse(button("Skills and commands").exists, "the computer has none for a Mono's chat")
    }

    func testASessionOffersItsSkillsAndCommands() {
        launch("-screen", "s32")
        XCTAssertTrue(app.staticTexts["Skills"].waitForExistence(timeout: 5))
        tapAtRest(button("Done"))
        tapAtRest(app.buttons["Add"].firstMatch)
        tapAtRest(button("Skills and commands"))
        XCTAssertTrue(app.staticTexts["Skills"].waitForExistence(timeout: 5), "the next sheet comes")
    }

    func testTheNameHintCanBeRead() {
        launch()
        tapAtRest(app.buttons["New Mono"].firstMatch)
        let name = app.textFields["Name your Mono"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        rest(name)
        XCTAssertEqual(name.value as? String, "", "the field is empty")
        XCTAssertGreaterThanOrEqual(contrast(name), 4.5)
    }

    /// The contrast of the words of an element with what is behind them, from its picture: the commonest colour is the
    /// ground, and the words are the 98th of a hundred steps from the darkest pixel to the lightest.
    private func contrast(_ element: XCUIElement) -> Double {
        guard let image = element.screenshot().image.cgImage else { return 0 }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func linear(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let light = stride(from: 0, to: pixels.count, by: 4).map {
            0.2126 * linear(pixels[$0]) + 0.7152 * linear(pixels[$0 + 1]) + 0.0722 * linear(pixels[$0 + 2])
        }
        let ground = Dictionary(grouping: light) { $0 }.max { $0.value.count < $1.value.count }?.key ?? 0
        let words = light.sorted()[light.count * 98 / 100]
        return (max(ground, words) + 0.05) / (min(ground, words) + 0.05)
    }
}
