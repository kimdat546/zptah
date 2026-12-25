import XCTest

/// A long chat whose turns arrive after the page is on screen, with earlier pages to load, opened from Home.
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves pictures.
final class LongChatTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(itemsAfter: Int, olderAfter: Int, _ more: String...) {
        app.launchArguments = ["-hideSampleTag", "YES", "-longChat", "YES", "-itemsAfter", "\(itemsAfter)", "-olderAfter", "\(olderAfter)"] + more
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private var end: XCUIElement { app.staticTexts["End of answer 100."].firstMatch }
    private var jump: XCUIElement { app.buttons["Go to the latest message"].firstMatch }

    private func open() {
        let pixel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel'")).firstMatch
        XCTAssertTrue(pixel.waitForExistence(timeout: 10))
        pixel.tap()
    }

    private func onScreen(_ element: XCUIElement) -> Bool { element.exists && app.frame.contains(element.frame) && element.isHittable }

    /// The number of the first question or end of an answer that is on screen, and where it is.
    private func marks() -> [(label: String, y: CGFloat)] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [(String, CGFloat)] = []
        func walk(_ element: any XCUIElementSnapshot) {
            let label = element.label
            if label.hasPrefix("End of answer") || label.contains("Question "), element.frame.minY > 100, element.frame.maxY < app.frame.height - 100, element.frame.height > 0 { found.append((String(label.prefix(40)), element.frame.minY)) }
            element.children.forEach(walk)
        }
        walk(root)
        return found
    }

    /// Opened several times, with fast and slow pages: always its end, and still its end a few seconds later.
    func testALongChatOpensAtItsEndAndStaysThere() {
        for (index, (items, older)) in [(0, 50), (300, 50), (300, 1500), (900, 300)].enumerated() {
            launch(itemsAfter: items, olderAfter: older)
            for time in 1...3 {
                open()
                XCTAssertTrue(end.waitForExistence(timeout: 10), "the last message, items after \(items) ms")
                for second in 0..<4 {
                    shot("long-\(index)-\(time)-\(second)")
                    XCTAssertTrue(onScreen(end), "the end is on screen \(second) s after it opened (items \(items) ms, older \(older) ms, time \(time))")
                    XCTAssertFalse(jump.exists, "no button at the end")
                    Thread.sleep(forTimeInterval: 1)
                }
                app.buttons["Back"].tap()
            }
        }
    }
}
