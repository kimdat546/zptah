import UIKit
import XCTest

/// "Add to chat" in the menu of selected text, in an answer and in a file.
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class SelectionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String) {
        app.launchArguments = ["-hideSampleTag", "YES", "-screen", screen]
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func words(_ start: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    private func item(_ name: String) -> XCUIElement { (app.menuItems.matching(identifier: name).allElementsBoundByIndex + app.buttons.matching(identifier: name).allElementsBoundByIndex).first ?? app.menuItems[name] }
    private var add: XCUIElement { item("Add to chat") }
    private var box: XCUIElement { app.textViews.matching(NSPredicate(format: "label BEGINSWITH 'Send a follow-up' OR label BEGINSWITH 'Message'")).firstMatch }
    private var typed: String { box.value as? String ?? "" }

    /// Selects the word at this place of a text and waits for the menu.
    private func select(_ text: XCUIElement, x: CGFloat = 0.5, y: CGFloat = 0.5) {
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.6)
        text.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).doubleTap()
        let copy = NSPredicate(format: "label == 'Copy'")
        let shown = app.descendants(matching: .any).matching(copy).firstMatch.waitForExistence(timeout: 5)
        if !shown { shot("selection-no-menu") }
        XCTAssertTrue(shown, "the menu")
    }

    func testAnAnswerIsQuotedAndNotSent() {
        launch("selection")
        let bubbles = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You'"))
        select(words("Phiên"), x: 0.03, y: 0.25)
        shot("selection-menu")
        XCTAssertTrue(add.exists)
        XCTAssertLessThan(add.frame.minX, item("Copy").frame.minX, "the first item")
        let before = bubbles.count
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the box has the focus")
        XCTAssertEqual(typed, "> Phiên\n\n")
        XCTAssertTrue(add.waitForNonExistence(timeout: 3), "the selection is closed")
        box.typeText("Why?")
        XCTAssertEqual(typed, "> Phiên\n\nWhy?", "the cursor is after the quote")
        shot("selection-added")
        XCTAssertEqual(bubbles.count, before, "nothing is sent")

        // Again, with words in the box and the keyboard up.
        select(words("Heading"))
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 3))
        XCTAssertEqual(typed, "> Phiên\n\nWhy?\n\n> Heading\n\n")
        box.typeText("And")
        XCTAssertEqual(typed, "> Phiên\n\nWhy?\n\n> Heading\n\nAnd")
        shot("selection-two")
    }

    func testEveryPartOfAnAnswerHasTheItem() {
        for (start, word) in [("Listed", "Listed"), ("Quoted", "Quoted"), ("Celled", "Celled"), ("let first", "let")] {
            launch("selection")
            select(words(start), x: start == "let first" ? 0.04 : 0.5, y: start == "let first" ? 0.25 : 0.5)
            shot("selection-\(word)")
            XCTAssertTrue(add.exists, start)
            add.tap()
            XCTAssertTrue(add.waitForNonExistence(timeout: 3))
            XCTAssertEqual(typed, "> \(word)\n\n")
        }
    }

    func testALongTableIsSelectableAfterATap() {
        launch("selection")
        let cell = words("Row2")
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let before = cell.frame
        cell.tap()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cell.frame, before, "nothing moves")
        select(cell)
        shot("selection-long-table")
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 3))
        XCTAssertEqual(typed, "> Row2\n\n")
    }

    func testTheItemsOfTheSystemStay() {
        launch("selection")
        select(words("Phiên"), x: 0.03, y: 0.25)
        var seen: Set<String> = []
        for page in 0..<4 {
            for name in ["Add to chat", "Copy", "Look Up", "Translate", "Share…", "Share"] where item(name).exists { seen.insert(name) }
            shot("selection-page-\(page)")
            let next = app.buttons["Next Page"].firstMatch
            guard next.exists, next.isEnabled else { break }
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(seen.isSuperset(of: ["Add to chat", "Copy", "Look Up", "Translate"]), "\(seen)")
        XCTAssertFalse(seen.isDisjoint(with: ["Share…", "Share"]), "\(seen)")
    }

    func testALineOfAFileIsNamedInTheChat() {
        launch("chatFiles")
        let link = app.links.matching(NSPredicate(format: "label CONTAINS 'session.ts'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        link.tap()
        // Line 13 of the file is a "}" as well; line 12 reads like no other.
        select(words("  return session"), x: 0.4)
        shot("selection-file")
        XCTAssertTrue(add.exists)
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "in the chat, ready to type")
        XCTAssertEqual(typed, "@src/auth/session.ts (line 12)\n\n")
        box.typeText("Why?")
        XCTAssertEqual(typed, "@src/auth/session.ts (line 12)\n\nWhy?")
        shot("selection-file-added")
    }

    func testWithoutAChatThereIsNoItem() {
        launch("s67")
        select(words("  return session"), x: 0.4)
        shot("selection-file-no-chat")
        XCTAssertFalse(add.exists)
    }

    /// As on the desktop: a preview has no lines to name.
    func testThePreviewOfAFileHasNoItem() {
        launch("chatFiles")
        let link = app.links.matching(NSPredicate(format: "label CONTAINS 'README.md'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        link.tap()
        select(words("The shop"), x: 0.05)
        XCTAssertFalse(add.exists)
    }
}
