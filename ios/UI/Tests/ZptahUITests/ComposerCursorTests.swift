import XCTest
@testable import ZptahUI

/// The line with the cursor is inside the margin of a message box that scrolls, without a keyboard.
@MainActor
final class ComposerCursorTests: XCTestCase {
    private var window: UIWindow!

    override func tearDown() async throws { window = nil }

    /// Six lines high, as the box at its largest.
    private func box(_ text: String, size: CGFloat = 16) -> PasteTextView {
        let view = PasteTextView()
        view.font = .systemFont(ofSize: size)
        view.textContainerInset = UIEdgeInsets(top: 16, left: 17, bottom: 16, right: 17)
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = true
        view.frame = CGRect(x: 0, y: 0, width: 360, height: ceil(6 * view.font!.lineHeight) + 32)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(view)
        window.isHidden = false
        view.text = text
        return view
    }

    private func put(_ place: Int, in view: PasteTextView) {
        view.selectedRange = NSRange(location: place, length: 0)
        view.showCursor()
        view.layoutIfNeeded()
    }

    private func check(_ view: PasteTextView, _ what: String, line: UInt = #line) {
        view.layoutIfNeeded()
        let cursor = view.caretRect(for: view.selectedTextRange!.end)
        XCTAssertGreaterThanOrEqual(view.bounds.maxY - cursor.maxY, 15, "under the cursor: \(what)", line: line)
        XCTAssertGreaterThanOrEqual(cursor.minY - view.bounds.minY, 15, "over the cursor: \(what)", line: line)
    }

    private let lines = (1...20).map { "Dòng \($0) chữ tiếng Việt" }.joined(separator: "\n")

    func testEveryPlaceOfTheCursorIsInSight() {
        for size in [16, 34] as [CGFloat] {
            let view = box(lines, size: size), end = (lines as NSString).length
            for place in Array(stride(from: end, through: 0, by: -7)) + Array(stride(from: 0, through: end, by: 11)) + [end] {
                put(place, in: view)
                check(view, "at \(place), size \(size)")
            }
        }
    }

    /// iOS brings the cursor to the edge of the box only.
    func testAnOffsetThatHidesTheLineIsCorrected() {
        let view = box(lines)
        put((lines as NSString).length, in: view)
        let right = view.contentOffset.y
        view.contentOffset.y = right - 16
        check(view, "after iOS scrolled")
        XCTAssertEqual(view.contentOffset.y, right, accuracy: 1)
    }

    func testASelectedWordIsInSightAndASelectionOfAllDoesNotMoveTheBox() {
        let view = box(lines)
        view.selectedRange = NSRange(location: (lines as NSString).length - 4, length: 4)
        view.showCursor()
        check(view, "a word")
        view.contentOffset.y = 30
        view.selectedRange = NSRange(location: 0, length: (lines as NSString).length)
        view.showCursor()
        view.layoutIfNeeded()
        XCTAssertEqual(view.contentOffset.y, 30, accuracy: 0.5)
    }

    func testAChangedHeightKeepsTheLine() {
        let view = box(lines)
        put((lines as NSString).length, in: view)
        view.frame.size.height -= 40
        check(view, "smaller")
        view.frame.size.height += 60
        check(view, "larger")
    }

    func testReadingFurtherUpIsLeftAloneUntilTheWordsChange() {
        let view = box(lines)
        put((lines as NSString).length, in: view)
        view.leaveCursor()
        view.contentOffset.y = 20
        view.frame.size.height -= 10
        view.layoutIfNeeded()
        XCTAssertEqual(view.contentOffset.y, 20, accuracy: 0.5)
        view.showCursor()
        check(view, "typed")
    }
}
