import Foundation
import UIKit
import ZptahUI

/// Messages with files: `-screen sent|sentGrid|sentSending|sentFailed|sentElsewhere|sentElsewhereOld`.
extension SampleBackend {
    func sendFiles(_ message: OutgoingMessage, to chat: ChatStore) async throws {
        try? await Task.sleep(for: sampleFilesTake)
        if sampleRefusesFiles {
            sampleRefusesFiles = false
            throw SendRefused(code: "busy")
        }
        sent.append(message.text)
        chat.items.append(Samples.sent("sent-\(sent.count)", message.text, minutes: Double(sent.count), files: message.attachments.count))
        chat.items.append(ChatItem(id: "reply-\(sent.count)", .text("This is a sample reply. No computer is connected.")))
    }

    func showSentFiles(_ screen: String) -> Bool {
        let pixel = Samples.pixel
        let reply = { (id: String, text: String) in ChatItem(id: id, .text(text)) }
        func open(_ setup: @escaping (ChatStore) -> Void) {
            openChat(pixel, opensAtTop: false) { chat in
                chat.subtitle = "Online · storefront"
                chat.catalog = Samples.catalog(access: "auto")
                setup(chat)
            }
        }
        switch screen {
        case "sent":
            store.sentFiles?.remember("The button is cut off here", [Samples.photo("cut", 1179, 2556, .systemIndigo)], in: pixel)
            store.sentFiles?.remember("And the log", [ComposerAttachment(name: "error.log", mimeType: "text/plain", data: Data("boom".utf8))], in: pixel)
            open { chat in
                chat.items = [
                    Samples.sent("elsewhere", "", minutes: -9, files: 2),
                    reply("a", "I see both. The second one is older."),
                    Samples.sent("one", "The button is cut off here", minutes: -6, files: 1),
                    reply("b", "The width is fixed. I will let it grow."),
                    Samples.sent("log", "And the log", minutes: -1, files: 1),
                ]
            }
        case "sentGrid":
            store.sentFiles?.remember("", [Samples.photo("wide", 1600, 900, .systemOrange)], in: pixel)
            store.sentFiles?.remember("Three sizes", [Samples.photo("g1", 1179, 2556, .systemIndigo), Samples.photo("g2", 900, 900, .systemTeal), Samples.photo("g3", 1600, 900, .systemPink),
                                                      Samples.photo("g4", 700, 900, .systemGreen), ComposerAttachment(name: "notes.pdf", mimeType: "application/pdf", data: Data("x".utf8))], in: pixel)
            open { chat in
                chat.items = [
                    Samples.sent("wide", "", minutes: -6, files: 1),
                    reply("a", "That is the checkout page."),
                    Samples.sent("grid", "Three sizes", minutes: -1, files: 5),
                ]
            }
        case "sentElsewhere", "sentElsewhereOld":
            // From another device. The older computer names nothing.
            store.sendsPictures = screen == "sentElsewhere"
            let sent = { (id: String, text: String, minutes: Double, files: [String]) in
                Samples.sent(id, text, minutes: minutes, files: files.count, listed: files.map { .init(name: $0, isPicture: !$0.hasSuffix(".pdf")) })
            }
            open { chat in
                chat.items = [
                    sent("three", "", -9, ["home.png", "gone.png", "cart.png"]),
                    reply("a", "I see them."),
                    sent("both", "The width is wrong here", -6, ["shot.png", "notes.pdf"]),
                    reply("b", "I will let it grow."),
                ]
            }
        case "sentSending", "sentFailed":
            // The next one takes long, or is refused once.
            sampleFilesTake = .seconds(screen == "sentSending" ? 6 : 1)
            sampleRefusesFiles = screen == "sentFailed"
            open { chat in
                chat.items = (1...6).flatMap { n in
                    [Samples.sent("ask\(n)", "Question \(n)", minutes: Double(n - 20), files: 0), reply("a\(n)", "Answer \(n). " + String(repeating: "Some more words to fill the page. ", count: 5))]
                }
                chat.draft = "Look at this"
                chat.attachments = [Samples.photo("now", 1179, 2556, .systemIndigo)]
            }
        default: return false
        }
        return true
    }
}

extension Samples {
    static func sent(_ id: String, _ text: String, minutes: Double, files: Int, listed: [ListedFiles.File]? = nil) -> ChatItem {
        let at = SampleBackend.now.addingTimeInterval(minutes * 60)
        return ChatItem(id: id, .user(text), own: .init(time: at.formatted(date: .omitted, time: .shortened), at: at, files: files, listed: listed.map { ListedFiles(turnId: "t0", itemId: id, files: $0) }))
    }

    static func photo(_ id: String, _ width: CGFloat, _ height: CGFloat, _ color: UIColor) -> ComposerAttachment {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.white.setFill()
            for row in 0..<4 { context.fill(CGRect(x: width * 0.1, y: height * (0.12 + 0.2 * CGFloat(row)), width: width * 0.8, height: height * 0.12)) }
        }
        return ComposerAttachment(id: "sample-\(id)", name: "\(id).jpg", mimeType: "image/jpeg", data: data)
    }
}
