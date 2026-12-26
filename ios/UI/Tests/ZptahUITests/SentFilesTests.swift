import XCTest
@testable import ZptahUI
@testable import ZptahWire

private final class FilesComputer: ComposerBackend {
    var canRequestControl: Bool { false }
    var canAddToFolder: Bool { false }
    var refusal: Error?
    /// Runs while the message is on its way.
    var during: (() -> Void)?

    func requestControl(again: Bool) async throws {}
    func withdrawControl() async throws {}
    func controlIsAsked() async throws -> Bool { false }
    func refresh() async {}
    func reread() async throws {}
    func open(_ chat: ChatStore) {}
    func close(_ chat: ChatStore) {}
    func stop(_ chat: ChatStore) async throws {}
    func answer(_ request: ApprovalRequest, with answer: ApprovalPolicy.Answer) async throws {}
    func answer(_ question: QuestionRequest, in chat: ChatStore, with answer: QuestionAnswer?) async throws {}
    func switchComputer() {}
    func send(_ text: String, to chat: ChatStore) async throws {}
    func send(_ message: OutgoingMessage, to chat: ChatStore) async throws {
        during?()
        if let refusal { throw refusal }
    }
    func loadCatalog(_ chat: ChatStore) async throws {}
    func loadUsage(_ chat: ChatStore) async throws {}
    func configure(_ change: SessionChange, in chat: ChatStore) async throws {}
    func commands(for chat: ChatStore) async throws -> [SlashItem] { [] }
    func run(_ command: String, enabled: Bool?, text: String?, in chat: ChatStore) async throws -> String? { nil }
    func handoff(_ chat: ChatStore) async throws -> ChatRef { chat.ref }
    func resumeUsage(_ chat: ChatStore, atReset: Bool, enabled: Bool, wake: Bool) async throws {}
}

/// The files of the user's own messages: where they stand, and that a picture is never on another message.
@MainActor
final class SentFilesTests: XCTestCase {
    private let pixel = ChatRef(.mono, id: "m", title: "Pixel")

    private func picture(_ name: String = "photo-1.jpg", _ width: CGFloat = 400, _ height: CGFloat = 200) -> ComposerAttachment {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return ComposerAttachment(name: name, mimeType: "image/jpeg", data: data)
    }

    private func item(_ id: String, _ text: String, at: Double, files: Int = 1) -> ChatItem {
        ChatItem(id: id, .user(text), own: .init(at: Date(timeIntervalSince1970: at), files: files))
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sent-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func names(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// A chat with one older message.
    private func chat(_ all: SentFiles, _ ref: ChatRef? = nil, computer: String = "A") -> ChatStore {
        let chat = ChatStore(ref ?? pixel)
        chat.sent = SentFilesOfComputer(all, computer: computer)
        chat.items = [item("old", "Look", at: 100)]
        return chat
    }

    private func send(_ text: String, _ files: [ComposerAttachment], in chat: ChatStore, _ computer: FilesComputer? = nil) async {
        chat.draft = text
        chat.attachments = files
        await chat.send(with: computer ?? FilesComputer(), computer: "Studio")
    }

    // MARK: The rows

    func testFilesBelongToTheMessageAndNotToARowOfTheirOwn() throws {
        let json = #"{"id":"t","items":[{"type":"user","id":"a","text":"Look","at":1800000000000,"attachments":1},{"type":"user","id":"b","text":"","at":1800000001000,"attachments":3},{"type":"user","id":"c","text":"","attachments":0},{"type":"user","id":"d","text":"Odd","attachments":"x"},{"type":"text","id":"e","text":"Yes"}]}"#
        let turn = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? Wire.Object)
        let rows = Wire.chat(turns: [turn], speaker: nil, now: .now)
        XCTAssertEqual(rows.map(\.content), [.user("Look"), .user(""), .user("Odd"), .text("Yes")])
        XCTAssertEqual(rows.map { $0.own?.files ?? 0 }, [1, 3, 0, 0])
    }

    func testAMessageOfFilesOnlyIsFoundAfterASend() {
        let chat = ChatStore(pixel)
        chat.items = [item("a", "", at: 1), item("b", "", at: 2)]
        XCTAssertTrue(chat.shows("", after: ["a"]))
        XCTAssertFalse(chat.shows("", after: ["a", "b"]))
        XCTAssertFalse(chat.shows("Words", after: ["a"]))
    }

    func testTilesKeepTheShapeWithinBounds() {
        let one = { MessageFiles.tile(MessageFile(SentFile(self.picture("x", $0, $1))), of: 1) }
        XCTAssertEqual(one(400, 200), CGSize(width: 240, height: 120))
        XCTAssertEqual(one(600, 1300).height, 280)
        XCTAssertGreaterThanOrEqual(one(100, 3000).width, 96)
        XCTAssertGreaterThanOrEqual(one(3000, 100).height, 72)
        let rows = { (count: Int) in MessageFiles.rows((0..<count).map { MessageFile(SentFile(self.picture("\($0)"))) }).map(\.count) }
        XCTAssertEqual(rows(1), [1])
        XCTAssertEqual(rows(2), [2])
        XCTAssertEqual(rows(3), [3])
        XCTAssertEqual(rows(4), [2, 2])
        XCTAssertEqual(rows(10), [3, 3, 3, 1])
        XCTAssertNil(SentFile(ComposerAttachment(name: "x.png", mimeType: "image/png", data: Data("no".utf8))).width, "a chip")
    }

    // MARK: Sending

    func testAPictureIsInTheChatWhileItIsSentAndThenOnItsMessage() async {
        let chat = chat(SentFiles(folder: nil)), computer = FilesComputer(), file = picture()
        computer.during = {
            XCTAssertEqual(chat.outgoing?.attachments, [file])
            XCTAssertEqual(chat.outgoing?.taken, false)
            XCTAssertEqual(chat.draft, "")
            XCTAssertTrue(chat.attachments.isEmpty)
        }
        await send("Look", [file], in: chat, computer)
        XCTAssertEqual(chat.outgoing?.taken, true, "until the chat has it")
        chat.items.append(item("new", "Look", at: 200))
        XCTAssertNil(chat.outgoing)
        XCTAssertEqual(chat.knownFiles, ["new": .files([SentFile(file)])], "and not on the older one")
    }

    func testTheMessageMayComeBeforeTheAnswer() async {
        let chat = chat(SentFiles(folder: nil)), computer = FilesComputer(), file = picture()
        computer.during = {
            chat.items.append(self.item("new", "Look", at: 200))
            XCTAssertNil(chat.outgoing, "not twice")
            XCTAssertEqual(chat.knownFiles["new"], .files([SentFile(file)]))
        }
        await send("Look", [file], in: chat, computer)
        XCTAssertNil(chat.outgoing)
    }

    func testARefusedMessageKeepsItsPictureForTheRetry() async {
        let all = SentFiles(folder: nil), chat = chat(all), computer = FilesComputer(), file = picture()
        computer.refusal = SendRefused(code: "busy")
        await send("Look", [file], in: chat, computer)
        XCTAssertNil(chat.outgoing)
        XCTAssertEqual(chat.unsent?.attachments, [file])
        XCTAssertTrue(all.sends.isEmpty)
        computer.refusal = nil
        await chat.retry(with: computer, computer: "Studio")
        XCTAssertNil(chat.unsent)
        chat.items.append(item("new", "Look", at: 200))
        XCTAssertEqual(chat.knownFiles["new"], .files([SentFile(file)]))
    }

    func testALostAnswerStillFindsItsMessage() async {
        let chat = chat(SentFiles(folder: nil)), computer = FilesComputer(), file = picture()
        computer.refusal = SendRefused(code: "timeout")
        await send("Look", [file], in: chat, computer)
        XCTAssertNotNil(chat.unsent)
        chat.items.append(item("new", "Look", at: 200))
        chat.checkOutbox()
        XCTAssertNil(chat.unsent)
        XCTAssertEqual(chat.knownFiles["new"], .files([SentFile(file)]))
    }

    func testAMessageThatCouldNotLeaveGoesBackIntoTheBox() async {
        let chat = chat(SentFiles(folder: nil)), computer = FilesComputer(), file = picture(), other = picture("later.jpg")
        for refusal in [BackendError("No"), SendRefused(code: "wake_required")] as [Error] {
            computer.refusal = refusal
            chat.replyTo = "Earlier words"
            // Something is added meanwhile.
            computer.during = { chat.attachments.append(other) }
            await send("Look", [file], in: chat, computer)
            XCTAssertEqual(chat.draft, "Look")
            XCTAssertEqual(chat.replyTo, "Earlier words")
            XCTAssertEqual(chat.attachments, [file, other])
            XCTAssertNil(chat.outgoing)
        }
    }

    func testTheWordsOfAMessageOnItsWayOutliveTheApp() {
        let writing = Writing()
        writing.outgoing = OutgoingFiles(text: "Look", attachments: [picture()])
        XCTAssertEqual(writing.kept(pixel).unsent?.text, "Look")
        XCTAssertEqual(writing.kept(pixel).unsent?.mayHaveArrived, true)
        writing.outgoing?.taken = true
        XCTAssertNil(writing.kept(pixel).unsent)
    }

    // MARK: No wrong match

    func testOtherMessagesNeverGetThePicture() async {
        let all = SentFiles(folder: nil), chat = chat(all)
        await send("Look", [picture()], in: chat)
        chat.items.append(contentsOf: [item("words", "Look at", at: 200), item("count", "Look", at: 201, files: 2), item("none", "Look", at: 202, files: 0)])
        XCTAssertTrue(chat.knownFiles.isEmpty)
        // An earlier page.
        chat.items.insert(item("older", "Look", at: 50), at: 0)
        XCTAssertTrue(chat.knownFiles.isEmpty)
        for other in [self.chat(all, ChatRef(.session, id: "m", title: "Same id")), self.chat(all, computer: "B")] {
            other.items.append(item("new", "Look", at: 200))
            XCTAssertTrue(other.knownFiles.isEmpty)
        }
    }

    func testTwoMessagesForOneSendShowNeither() async {
        let chat = chat(SentFiles(folder: nil))
        await send("Look", [picture()], in: chat)
        chat.isWorking = true
        chat.items.append(contentsOf: [item("a", "Look", at: 200), item("b", "Look", at: 201)])
        XCTAssertTrue(chat.knownFiles.isEmpty, "one came from another device, and nothing says which")
    }

    func testAPictureWithoutWordsIsHiddenUntilItIsCertain() async {
        let chat = chat(SentFiles(folder: nil)), mine = picture()
        chat.isWorking = true
        await send("", [mine], in: chat)
        // From the computer, before this one had its turn.
        chat.items.append(item("theirs", "", at: 200))
        XCTAssertEqual(chat.knownFiles["theirs"], .unsure([SentFile(mine)]))
        chat.items.append(item("mine", "", at: 201))
        XCTAssertTrue(chat.knownFiles.isEmpty)

        let alone = self.chat(SentFiles(folder: nil))
        alone.isWorking = true
        await send("", [mine], in: alone)
        alone.items.append(item("mine", "", at: 200))
        alone.isWorking = false
        XCTAssertEqual(alone.knownFiles["mine"], .files([SentFile(mine)]))
    }

    func testOnceCertainLaterMessagesAndNewRowIdsChangeNothing() async {
        let chat = chat(SentFiles(folder: nil)), first = picture("1.jpg"), second = picture("2.jpg")
        await send("", [first], in: chat)
        chat.items.append(item("a", "", at: 200))
        chat.items.append(item("theirs", "", at: 300))
        XCTAssertEqual(chat.knownFiles, ["a": .files([SentFile(first)])])
        await send("", [second], in: chat)
        chat.items.append(item("b", "", at: 400))
        XCTAssertEqual(chat.knownFiles, ["a": .files([SentFile(first)]), "b": .files([SentFile(second)])])
        // The computer counts its rows anew after a restart: the id of one is now another message.
        chat.items = [item("b", "", at: 200), item("a", "", at: 300)]
        XCTAssertEqual(chat.knownFiles, ["b": .files([SentFile(first)])])
    }

    func testAChatThatWasNotReadIsNotGuessedAt() async {
        let all = SentFiles(folder: nil), chat = ChatStore(pixel)
        chat.sent = SentFilesOfComputer(all, computer: "A")
        await send("Look", [picture()], in: chat)
        XCTAssertTrue(all.sends.isEmpty)
        chat.items = [item("x", "Look", at: 100)]
        XCTAssertTrue(chat.knownFiles.isEmpty)
    }

    // MARK: On disk

    func testPicturesAreKeptSmallAndFoundAfterARestart() async throws {
        let folder = folder(), all = SentFiles(folder: folder), chat = chat(all), file = picture("p.jpg", 3000, 1500)
        await send("Look", [file], in: chat)
        chat.items.append(item("new", "Look", at: 200))
        await all.settle()
        XCTAssertEqual(names(folder).count, 2, "the list and the picture")
        let again = SentFiles(folder: folder), page = self.chat(again)
        page.items.append(item("new", "Look", at: 200))
        guard case .files(let files) = page.knownFiles["new"], let known = files.first else { return XCTFail("not found") }
        XCTAssertEqual(known.width, 3000)
        let kept = await again.data(known)
        XCTAssertEqual(kept.flatMap { UIImage(data: $0) }?.size.width, 1200)
        let list = try String(contentsOf: folder.appendingPathComponent("list.json"), encoding: .utf8)
        XCTAssertFalse(list.contains("Look"), "the words are not written")
        // iOS emptied the caches.
        for name in names(folder) where name.hasSuffix("jpg") { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        let emptied = self.chat(SentFiles(folder: folder))
        emptied.items.append(item("new", "Look", at: 200))
        XCTAssertTrue(emptied.knownFiles.isEmpty, "the chip")
    }

    func testForgettingAComputerAndSigningOutRemoveThePictures() async {
        let folder = folder(), all = SentFiles(folder: folder)
        await send("Look", [picture()], in: chat(all))
        await send("Look", [picture()], in: chat(all, computer: "B"))
        await all.settle()
        XCTAssertEqual(names(folder).count, 3)
        all.remove(computer: "A")
        XCTAssertEqual(names(folder).count, 2)
        XCTAssertEqual(all.sends.map(\.computer), ["B"])
        all.keep(only: ["C"])
        await all.settle()
        XCTAssertEqual(names(folder), ["list.json"])
        // Signed out right after a send: nothing on its way comes back.
        await send("Look", [picture()], in: chat(all, computer: "C"))
        all.wipe()
        await all.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(all.sends.isEmpty)
    }

    func testTheOldestGoWhenThereIsTooMuch() async {
        let folder = folder(), all = SentFiles(folder: folder, limit: 1)
        await send("One", [picture()], in: chat(all))
        await all.settle()
        await send("Two", [picture()], in: chat(all))
        await all.settle()
        XCTAssertEqual(all.sends.map(\.words), [SentFiles.words("Two")])
        XCTAssertEqual(names(folder).count, 2)
    }
}
