import UniformTypeIdentifiers
import XCTest
@testable import ZptahUI

/// Paste in the message box takes pictures, as the attachment picker does.
@MainActor
final class PasteTests: XCTestCase {
    private func picture(_ side: CGFloat = 40) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func item(_ types: [UTType]) -> NSItemProvider {
        let item = NSItemProvider()
        for type in types {
            item.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
                done(Data(), nil)
                return nil
            }
        }
        return item
    }

    override func tearDown() async throws { UIPasteboard.general.items = [] }

    func testPasteIsOfferedForAPictureOnlyWhereFilesGo() {
        UIPasteboard.general.image = picture()
        let view = PasteTextView()
        XCTAssertFalse(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        view.onPastePictures = { _ in }
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
    }

    func testPasteHandsOverEveryPicture() {
        UIPasteboard.general.images = [picture(), picture()]
        let view = PasteTextView()
        var taken = 0
        view.onPastePictures = { taken = $0.count }
        view.paste(nil)
        XCTAssertEqual(taken, 2)
        XCTAssertEqual(view.text, "")
    }

    func testTheFirstFormSaysWhetherItIsAPicture() {
        XCTAssertTrue(PasteTextView.isPicture(item([.png])))
        XCTAssertTrue(PasteTextView.isPicture(item([.url, .jpeg, .plainText])), "a picture copied with its address")
        XCTAssertFalse(PasteTextView.isPicture(item([.utf8PlainText, .png])), "words with a rendering of them")
        XCTAssertFalse(PasteTextView.isPicture(item([.url])))
    }

    func testPastedPicturesAreAttachedAsPickedOnesAre() async {
        let chat = ChatStore(ChatRef(.session, id: "s", title: "One"))
        await chat.paste([NSItemProvider(object: picture()), NSItemProvider(object: picture(3000)), item([.png])])
        XCTAssertEqual(chat.attachments.count, 2)
        XCTAssertEqual(chat.attachments.last?.name, "photo-2.jpg")
        XCTAssertEqual(chat.attachments.last?.mimeType, "image/jpeg")
        XCTAssertEqual(chat.attachments.last.flatMap { UIImage(data: $0.data) }?.size.width, 2048)
        XCTAssertEqual(chat.info, "Photo scaled to 2048 px")
        XCTAssertEqual(chat.notices.map(\.title), ["A picture could not be read"])
        XCTAssertFalse(chat.wantsKeyboard)
    }

    func testPastedPicturesKeepTheLimitOfOneMessage() async {
        let chat = ChatStore(ChatRef(.session, id: "s", title: "One"))
        await chat.paste((1...12).map { _ in NSItemProvider(object: picture()) })
        XCTAssertEqual(chat.attachments.count, AttachmentRules.maxFiles)
        XCTAssertEqual(chat.notices.map(\.message), ["2 files were left out."])
    }
}
