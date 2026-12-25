import XCTest
@testable import ZptahUI

/// The small picture of an attachment, and the zoom shared with the image screen.
final class AttachmentPreviewTests: XCTestCase {
    private func png(_ width: CGFloat, _ height: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testAThumbnailIsDecodedSmallAndKeepsItsShape() async {
        let small = await PictureData.decode(png(3000, 1000), maxSide: AttachmentThumbnail.maxSide)
        XCTAssertEqual(small?.width, 192)
        XCTAssertEqual(small?.height, 64)
    }

    func testASmallPictureIsNotMadeLarger() {
        XCTAssertEqual(PictureData.image(png(40, 20), maxSide: 192)?.width, 40)
    }

    func testBytesThatAreNoPictureGiveNone() {
        XCTAssertNil(PictureData.image(Data("not a picture".utf8), maxSide: 192))
        XCTAssertNil(PictureData.image(Data(), maxSide: 192))
    }

    func testZoomStaysBetweenFitAndEightTimesAndFittingCentres() {
        var zoom = ImageZoom()
        zoom.set(20)
        XCTAssertEqual(zoom.percent, 800)
        zoom.dragged = CGSize(width: 30, height: 10)
        zoom.drop()
        XCTAssertEqual(zoom.offset, CGSize(width: 30, height: 10))
        XCTAssertEqual(zoom.dragged, .zero)
        zoom.set(0.2)
        XCTAssertEqual(zoom.percent, 100)
        XCTAssertEqual(zoom.offset, .zero)
    }
}
