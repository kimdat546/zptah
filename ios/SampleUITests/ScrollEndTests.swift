import UIKit
import XCTest

/// Offsets, as `ScrollMeasure` of the sample app reads them: the cursor's line is inside the message box with its margin,
/// and a chat is at its very end. `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class ScrollEndTests: XCTestCase {
    private var app: XCUIApplication!
    private var field: XCUIElement { app.textViews.firstMatch }
    private var jump: XCUIElement { app.buttons["Go to the latest message"].firstMatch }
    private static let vietnamese = "Mình đã sửa phần này rồi, nhờ bạn xem lại giúp những chỗ còn thiếu nhé. "

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func launch(_ arguments: String..., large: Bool = false) {
        app.launchArguments = ["-hideSampleTag", "YES", "-measure", "YES"] + arguments
            + (large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] : [])
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func measured() -> [String: Double] {
        let label = app.descendants(matching: .any)["measure"].firstMatch.label
        return (try? JSONSerialization.jsonObject(with: Data(label.utf8))) as? [String: Double] ?? [:]
    }

    // MARK: The message box

    private func cursorIsSeen(_ what: String, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 0.4)
        let now = measured()
        print("MEASURED box, \(what): \(now.filter { $0.key.lowercased().contains("cursor") || $0.key.hasPrefix("box") || $0.key.hasPrefix("margin") }.sorted { $0.key < $1.key })")
        guard let under = now["underCursor"], let over = now["overCursor"], let below = now["marginBottom"], let above = now["marginTop"] else {
            return XCTFail("nothing measured: \(what)", line: line)
        }
        XCTAssertGreaterThanOrEqual(under, below - 1, "the margin under the cursor: \(what)", line: line)
        XCTAssertGreaterThanOrEqual(over, above - 1, "the margin over the cursor: \(what)", line: line)
        XCTAssertGreaterThanOrEqual(now["seenUnderCursor"] ?? -1, -1, "the whole cursor is drawn: \(what)", line: line)
        XCTAssertGreaterThanOrEqual(now["seenOverCursor"] ?? -1, -1, "the whole cursor is drawn: \(what)", line: line)
    }

    /// `card`: with files and with the model and the access under the words, as on a phone with a computer.
    private func openBox(large: Bool, card: Bool = false) {
        launch("-screen", card ? "pictures" : "chat", large: large)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    private func typing(large: Bool, card: Bool = false) {
        let name = (large ? "large" : "default") + (card ? " card" : "")
        openBox(large: large, card: card)
        for n in 1...8 {
            field.typeText(Self.vietnamese)
            cursorIsSeen("\(name), typed \(n)")
        }
        shot("box-\(name)-typed")
        for n in 1...3 {
            field.typeText("\n")
            cursorIsSeen("\(name), new line \(n)")
        }
        field.typeText("Dòng cuối")
        cursorIsSeen("\(name), the last line")
        shot("box-\(name)-lines")
        for n in 1...4 {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 15))
            cursorIsSeen("\(name), deleted \(n)")
        }
    }

    func testTheTypedLineIsSeen() { typing(large: false) }
    func testTheTypedLineIsSeenInLargeText() { typing(large: true) }
    func testTheTypedLineIsSeenAboveTheModelAndAccess() { typing(large: false, card: true) }

    private func pasting(large: Bool) {
        let name = large ? "large" : "default"
        UIPasteboard.general.string = (1...12).map { "Dòng \($0): " + Self.vietnamese }.joined(separator: "\n")
        openBox(large: large)
        field.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"].firstMatch
        if !paste.waitForExistence(timeout: 3) { field.tap() }
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        cursorIsSeen("\(name), pasted")
        XCTAssertEqual(measured()["boxScrolls"], 1)
        shot("box-\(name)-pasted")
        field.typeText(" và thêm")
        cursorIsSeen("\(name), typed after pasting")

        // Reading further up is left alone, also when the box is laid out again, until something is typed.
        field.swipeDown(velocity: .slow)
        Thread.sleep(forTimeInterval: 1)
        let up = measured()["boxOffset"] ?? 0
        XCTAssertLessThan(measured()["underCursor"] ?? 0, 0, "read further up")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(measured()["boxOffset"] ?? -1, up, accuracy: 1, "left where it is read")
        field.typeText("x")
        cursorIsSeen("\(name), typed after reading")

        // The cursor put into another line.
        field.swipeDown(velocity: .slow)
        Thread.sleep(forTimeInterval: 1)
        for y in [0.12, 0.5, 0.88] {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: y)).tap()
            cursorIsSeen("\(name), tapped at \(y)")
            Thread.sleep(forTimeInterval: 0.6)
        }
        field.typeText("\n")
        cursorIsSeen("\(name), a new line in the middle")
    }

    func testThePastedTextEndsInSight() { pasting(large: false) }
    func testThePastedTextEndsInSightInLargeText() { pasting(large: true) }

    func testAKeptDraftComesBackAtItsEnd() {
        launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel, Needs you'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: Self.vietnamese, count: 7))
        app.buttons["Back"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        cursorIsSeen("a draft")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("x")
        cursorIsSeen("a draft typed on")
    }

    // MARK: The chat

    private func open(_ kind: String, large: Bool = false) {
        launch("-longChat", "YES", "-itemsAfter", "300", "-olderAfter", "300", "-longKind", kind, large: large)
        let pixel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel'")).firstMatch
        XCTAssertTrue(pixel.waitForExistence(timeout: 10))
        pixel.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'End of answer'")).firstMatch.waitForExistence(timeout: 10))
    }

    private func isAtTheEnd(_ what: String, after wait: TimeInterval = 1, line: UInt = #line) {
        Thread.sleep(forTimeInterval: wait)
        let now = measured()
        print("MEASURED chat, \(what): \(now.filter { ["below", "above", "content", "page"].contains($0.key) }.sorted { $0.key < $1.key })")
        guard let below = now["below"], let above = now["above"] else { return XCTFail("nothing measured: \(what)", line: line) }
        // A chat shorter than the page is at its top, with nothing to scroll.
        if (now["content"] ?? 0) <= (now["page"] ?? 0) { return XCTAssertEqual(above, 0, accuracy: 1, what, line: line) }
        XCTAssertEqual(below, 0, accuracy: 1, "distance to the end: \(what)", line: line)
    }

    private func staysAtTheEnd(_ kind: String, large: Bool = false) {
        let name = (kind.isEmpty ? "long" : kind) + (large ? ", large" : "")
        open(kind, large: large)
        isAtTheEnd("\(name), opened", after: 2)
        shot("chat-\(name)-opened")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        isAtTheEnd("\(name), keyboard")
        for n in 1...7 {
            field.typeText("dòng \(n)\n")
            isAtTheEnd("\(name), box with \(n + 1) lines", after: 0.6)
        }
        shot("chat-\(name)-box")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        isAtTheEnd("\(name), box smaller")
        app.buttons["Send"].tap()
        isAtTheEnd("\(name), sent", after: 1.5)
        shot("chat-\(name)-sent")
        guard measured()["content"] ?? 0 > (measured()["page"] ?? 0) + 100 else { return }
        // The keyboard goes with the drag, and the list is left where it was read.
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let away = measured()["above"] ?? 0
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(measured()["above"] ?? -1, away, accuracy: 1, "\(name): what is read does not move")
        jump.tap()
        isAtTheEnd("\(name), the arrow", after: 1.5)
        shot("chat-\(name)-arrow")
    }

    func testALongChatStaysAtItsEnd() { staysAtTheEnd("") }
    func testALongChatStaysAtItsEndInLargeText() { staysAtTheEnd("", large: true) }
    func testAShortChatStaysAtItsEnd() { staysAtTheEnd("short") }
    func testAChatThatEndsWithAPictureStaysAtItsEnd() { staysAtTheEnd("picture") }
    func testAChatWithPicturesStaysAtItsEnd() { staysAtTheEnd("photos") }
    func testAChatThatComesInTwoPartsStaysAtItsEnd() { staysAtTheEnd("twice") }

    func testAnAnswerBeingWrittenIsFollowedToItsEnd() {
        open("live")
        isAtTheEnd("written", after: 5)
        shot("chat-live")
    }

    func testClosingTheKeyboardLeavesTheEnd() {
        open("")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        isAtTheEnd("keyboard up")
        // Pulled down from the end and let go of there: the list ends where it began.
        let box = field.frame
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: box.minY - 60))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        if jump.waitForExistence(timeout: 1) { jump.tap() }
        isAtTheEnd("keyboard gone", after: 1.5)
    }
}
