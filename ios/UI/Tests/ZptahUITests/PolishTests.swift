import XCTest
@testable import ZptahUI

/// The rules of the collapsing header and of the sink of a pressed button.
final class PolishTests: XCTestCase {
    private let long: CGFloat = 2000

    private func scroll(_ header: inout HeaderCollapse, _ offsets: [CGFloat], range: CGFloat? = nil, byUser: Bool = true) -> HeaderCollapse.Mode {
        for offset in offsets { header.scrolled(to: offset, range: range ?? long, byUser: byUser) }
        return header.mode
    }

    func testItCollapsesDownTheListAndIsWholeAtTheTop() {
        var header = HeaderCollapse()
        XCTAssertEqual(scroll(&header, [0, 20, 48]), .expanded)
        XCTAssertEqual(scroll(&header, [70, 200, 400]), .compact)
        XCTAssertEqual(scroll(&header, [0]), .expanded)
    }

    func testAShortScrollUpBringsItBackWithTheFilters() {
        var header = HeaderCollapse()
        _ = scroll(&header, [0, 100, 600])
        XCTAssertEqual(scroll(&header, [590, 580]), .compact, "not yet far enough")
        XCTAssertEqual(scroll(&header, [570]), .revealed)
        XCTAssertEqual(scroll(&header, [575]), .revealed, "a finger that shakes does not hide it")
        XCTAssertEqual(scroll(&header, [590]), .compact)
        XCTAssertEqual(scroll(&header, [560]), .revealed)
        XCTAssertEqual(scroll(&header, [200, 59]), .expanded, "the filters in the list take over")
    }

    func testAListThatMovesByItselfBringsNothingBack() {
        var header = HeaderCollapse()
        _ = scroll(&header, [0, 100, 600])
        XCTAssertEqual(scroll(&header, [500, 300], byUser: false), .compact, "rows were removed above")
    }

    func testAShortListAndRubberBandsChangeNothing() {
        var header = HeaderCollapse()
        XCTAssertEqual(scroll(&header, [0, 60, 90, 40, -120, 0], range: 80), .expanded, "too short to collapse")
        XCTAssertEqual(scroll(&header, [200, 0, -90], range: -300), .expanded, "does not scroll at all")
        _ = scroll(&header, [0, 100, 400], range: 400)
        XCTAssertEqual(scroll(&header, [480, 440, 400], range: 400), .compact, "the bounce at the end is not a scroll up")
        XCTAssertEqual(scroll(&header, [-90, -40, 0], range: 400), .expanded, "pull to refresh")
    }

    func testAPressedButtonSinksUnlessMotionIsReduced() {
        XCTAssertEqual(Sink.scale(pressed: true, depth: .button, reduceMotion: false), 0.97)
        XCTAssertEqual(Sink.scale(pressed: true, depth: .row, reduceMotion: false), 0.98)
        XCTAssertEqual(Sink.scale(pressed: false, depth: .button, reduceMotion: false), 1)
        XCTAssertEqual(Sink.scale(pressed: true, depth: .button, reduceMotion: true), 1)
    }
}
