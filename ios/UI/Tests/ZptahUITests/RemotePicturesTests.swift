import XCTest
@testable import ZptahUI
@testable import ZptahWire

/// Files of a message that the computer names, and the pictures it sends (capability `messageAttachments`).
@MainActor
final class RemotePicturesTests: XCTestCase {
    /// Answers when the test says so.
    @MainActor private final class Computer {
        var asked: [(ask: PictureAsk, side: Int)] = []
        var answer: (PictureAsk) throws -> Data = { _ in Data() }
        var holds = false
        private var held: [CheckedContinuation<Void, Never>] = []

        func fetch(_ ask: PictureAsk, _ side: Int) async throws -> Data {
            asked.append((ask, side))
            if holds { await withCheckedContinuation { held.append($0) } }
            return try answer(ask)
        }

        func release() { let go = held; held = []; go.forEach { $0.resume() } }
        var names: [String] { asked.map(\.ask.name) }
    }

    private let pixel = ChatRef(.mono, id: "m", title: "Pixel")

    private func jpeg(_ width: CGFloat = 40, _ height: CGFloat = 20) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func ask(_ name: String = "shot.png", turn: String = "t0", at: Double? = 100, index: Int = 0) -> PictureAsk {
        PictureAsk(chat: pixel, turnId: turn, itemId: "r0", index: index, name: name, at: at.map(Date.init(timeIntervalSince1970:)))
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// The pictures in the folder, whatever computer they are of.
    private func files(_ folder: URL) -> [String] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == "jpg" }.map(\.lastPathComponent)
    }

    private func pictures(_ computer: Computer, _ all: SentFiles? = nil, of id: String = "A") -> RemotePictures {
        let pictures = RemotePictures(kept: SentFilesOfComputer(all ?? SentFiles(folder: nil), computer: id)) { try await computer.fetch($0, $1) }
        pictures.pauses = [.milliseconds(1), .milliseconds(1)]
        return pictures
    }

    private func until(_ what: String, line: UInt = #line, _ done: () -> Bool) async {
        for _ in 0..<2000 where !done() { try? await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func failure(_ read: () async throws -> Any) async -> PictureFailure? {
        do { _ = try await read(); return nil } catch { return error as? PictureFailure }
    }

    override func setUp() async throws { SentThumbnails.clear() }

    // MARK: The contract

    private func row(_ files: String, turn: String = "t1", more: String = #","at":1800000000000"#) throws -> ChatItem {
        let json = #"{"id":"\#(turn)","items":[{"type":"user","id":"r3","text":"Look"\#(more)\#(files)}]}"#
        let turn = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? Wire.Object)
        return try XCTUnwrap(Wire.chat(turns: [turn], speaker: nil, now: .now).first { if case .user = $0.content { true } else { false } })
    }

    func testNamesAndKindsAreRead() throws {
        let files = #","attachments":2,"files":[{"name":"shot.png","kind":"image"},{"name":"notes.pdf","kind":"file"}]"#
        let own = try XCTUnwrap(try row(files, turn: "p42t7").own)
        XCTAssertEqual(own.files, 2)
        XCTAssertEqual(own.listed, ListedFiles(turnId: "p42t7", itemId: "r3", files: [.init(name: "shot.png", isPicture: true), .init(name: "notes.pdf", isPicture: false)]), "an older page")
        XCTAssertEqual(try row(#","attachments":1,"files":[{"name":"a","kind":"hologram"}]"#).own?.listed?.files.first?.isPicture, false, "a newer kind")
    }

    func testAListThatDoesNotFitTheCountIsNotUsed() throws {
        for files in ["", #","files":[]"#, #","files":"x""#, #","files":[{"name":"a","kind":"image"}]"#,
                      #","files":[{"name":"a","kind":"image"},{"kind":"image"}]"#, #","files":[{"name":"a"},3]"#] {
            let own = try row(#","attachments":2"# + files).own
            XCTAssertEqual(own?.files, 2, files)
            XCTAssertNil(own?.listed, files)
        }
    }

    private func reply(_ data: Data, _ change: [String: Any] = [:]) -> Wire.Object {
        ["name": "shot.png", "mime": "image/jpeg", "encoding": "base64", "width": 40, "height": 20, "data": data.base64EncodedString()].merging(change) { $1 }
    }

    func testAReplyIsAPictureOfTheRightName() throws {
        let data = jpeg()
        XCTAssertEqual(try Wire.picture(reply(data), name: "shot.png"), data)
        let refused = { (json: Wire.Object) -> PictureFailure? in
            do { _ = try Wire.picture(json, name: "shot.png"); return nil } catch { return error as? PictureFailure }
        }
        XCTAssertEqual(refused(reply(data, ["name": "other.png"])), .moved)
        XCTAssertEqual(refused([:]), .moved)
        for change in [["mime": "image/svg+xml"], ["encoding": "utf8"], ["data": "not base64!"], ["data": ""], ["data": 3],
                       ["data": Data("<svg/>".utf8).base64EncodedString()]] as [[String: Any]] {
            XCTAssertEqual(refused(reply(data, change)), .unreadable, "\(change)")
        }
        let limit = Wire.maxPicture
        XCTAssertNil(refused(reply(data + Data(count: limit - data.count))))
        XCTAssertEqual(refused(reply(data + Data(count: limit - data.count + 1))), .unreadable)
    }

    func testEachRefusalHasItsWords() {
        let codes: [(String?, PictureFailure, retry: Bool)] = [
            ("not_found", .notFound, true), ("unsupported_target", .unreadable, false), ("too_large", .tooLarge, false), ("not_selected", .notSelected, true),
            ("revoked", .revoked, true), ("busy", .busy, true), ("rate_limited", .busy, true), ("timeout", .noAnswer, true),
            (nil, .other("Odd"), true), ("new_code", .other("Odd"), true),
        ]
        for (code, failure, retry) in codes {
            let read = PictureFailure.from(code: code, message: "Odd")
            XCTAssertEqual(read, failure)
            XCTAssertEqual(read.canRetry, retry, "\(failure)")
        }
        let all = Set(codes.map { $0.1.text("Studio") } + [PictureFailure.moved.text("Studio"), PictureFailure.offline.text("Studio")])
        XCTAssertEqual(all.count, 10, "no two the same: \(all)")
        XCTAssertTrue(all.contains("Odd"), "the computer's own words")
        XCTAssertEqual(PictureFailure.other("").text("Studio"), "Studio did not send it.")
        XCTAssertFalse(PictureFailure.other("a\u{202E}b").text("Studio").contains("\u{202E}"))
    }

    // MARK: What a row shows

    private let listed = ListedFiles(turnId: "t0", itemId: "r0", files: [.init(name: "shot.png", isPicture: true), .init(name: "notes.pdf", isPicture: false)])

    func testWithoutTheCapabilityOnlyTheNumberIsShown() {
        let own = ChatItem.Own(at: Date(timeIntervalSince1970: 100), files: 2, listed: listed)
        XCTAssertEqual(MessageFiles.files(own, nil, in: pixel, sendsPictures: false), .count(2))
        var older = own
        older.listed = nil
        XCTAssertEqual(MessageFiles.files(older, nil, in: pixel, sendsPictures: true), .count(2))
        guard case .known(let files) = MessageFiles.files(own, nil, in: pixel, sendsPictures: true) else { return XCTFail("not named") }
        XCTAssertEqual(files.map(\.name), ["shot.png", "notes.pdf"])
        XCTAssertEqual(files.map { $0.ask?.index }, [0, nil], "only a picture is asked for")
        XCTAssertEqual(MessageFiles.tile(files[0], of: 1), CGSize(width: 160, height: 160))
    }

    func testAPictureOfThisPhoneIsUsedFirst() {
        let sent = SentFile(ComposerAttachment(name: "shot.png", mimeType: "image/png", data: jpeg(400, 200)))
        let one = ListedFiles(turnId: "t0", itemId: "r0", files: [.init(name: "shot.png", isPicture: true)])
        let own = ChatItem.Own(at: Date(timeIntervalSince1970: 100), files: 1, listed: one)
        guard case .known(let files) = MessageFiles.files(own, .files([sent]), in: pixel, sendsPictures: true) else { return XCTFail() }
        XCTAssertEqual(files.first?.sent, sent)
        XCTAssertEqual(files.first?.size, CGSize(width: 400, height: 200), "in its own shape")
        XCTAssertEqual(files.first?.ask?.name, "shot.png", "for when the phone has it no more")
        var other = own
        other.listed?.files[0].name = "else.png"
        guard case .known(let renamed) = MessageFiles.files(other, .files([sent]), in: pixel, sendsPictures: true) else { return XCTFail() }
        XCTAssertNil(renamed.first?.ask)
        guard case .known(let certain) = MessageFiles.files(own, .unsure([sent]), in: pixel, sendsPictures: true) else { return XCTFail("the computer knows") }
        XCTAssertNil(certain.first?.sent)
        guard case .unsure = MessageFiles.files(own, .unsure([sent]), in: pixel, sendsPictures: false) else { return XCTFail("as before") }
    }

    // MARK: Asking

    func testAFewAtATimeAndTheOpenedOneFirst() async throws {
        let computer = Computer(), data = jpeg()
        computer.answer = { _ in data }
        computer.holds = true
        let pictures = pictures(computer)
        let tasks = (0..<5).map { n in Task { try await pictures.thumbnail(ask("\(n)", index: n), side: 400) } }
        await until("two are asked for") { computer.asked.count == 2 }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(computer.asked.count, 2)
        let open = Task { try await pictures.large(ask("4", index: 4)) }
        await until("the opened one") { computer.asked.count == 3 }
        XCTAssertEqual(computer.asked.last?.ask.name, "4")
        XCTAssertEqual(computer.asked.last?.side, 1600)
        computer.holds = false
        computer.release()
        for task in tasks { _ = try await task.value }
        _ = try await open.value
        XCTAssertEqual(computer.asked.count, 6)
    }

    func testARowThatGoesAwayIsNotAskedFor() async throws {
        let folder = folder(), all = SentFiles(folder: folder), computer = Computer(), data = jpeg()
        computer.answer = { _ in data }
        computer.holds = true
        let pictures = pictures(computer, all)
        let tasks = (0..<4).map { n in Task { try await pictures.thumbnail(ask("\(n)", index: n), side: 400) } }
        await until("two are asked for") { computer.asked.count == 2 }
        let started = Set(computer.names)
        // One that is on its way, and one that is not.
        let gone = [tasks[0], tasks[3]]
        gone.forEach { $0.cancel() }
        for task in gone {
            do { _ = try await task.value; XCTFail("cancelled") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        }
        computer.holds = false
        computer.release()
        for task in [tasks[1], tasks[2]] { _ = try await task.value }
        await all.settle()
        XCTAssertFalse(computer.names.contains("3") && !started.contains("3"), "never asked for")
        XCTAssertNil(pictures.drawn(ask("0"), side: 400), "its answer is dropped")
        XCTAssertEqual(files(folder).count, 2)
    }

    func testTwoRowsAskOnce() async throws {
        let computer = Computer(), data = jpeg()
        computer.answer = { _ in data }
        computer.holds = true
        let pictures = pictures(computer)
        let one = Task { try await pictures.thumbnail(ask(), side: 400) }, two = Task { try await pictures.thumbnail(ask(), side: 400) }
        await until("asked") { computer.asked.count == 1 }
        try await Task.sleep(for: .milliseconds(20))
        one.cancel()
        computer.holds = false
        computer.release()
        _ = try await two.value
        XCTAssertEqual(computer.asked.count, 1)
        _ = try await pictures.thumbnail(ask(), side: 400)
        XCTAssertEqual(computer.asked.count, 1, "from memory")
        XCTAssertNotNil(pictures.drawn(ask(turn: "p42t7"), side: 400), "also when the row has a new id")
        XCTAssertNil(pictures.drawn(ask(at: 101), side: 400), "not for another message with the same id")
        XCTAssertNil(pictures.drawn(ask(at: nil), side: 400))
    }

    func testABusyComputerIsAskedAgainAndThenLeftAlone() async {
        let computer = Computer(), data = jpeg()
        computer.answer = { _ in throw PictureFailure.busy }
        let pictures = pictures(computer)
        let failed = await failure { try await pictures.thumbnail(ask(), side: 400) }
        XCTAssertEqual(failed, .busy)
        XCTAssertEqual(computer.asked.count, 3)
        var times = 0
        computer.answer = { _ in times += 1; if times < 2 { throw PictureFailure.busy }; return data }
        let then = await failure { try await pictures.thumbnail(ask(), side: 400) }
        XCTAssertNil(then)
    }

    func testAFinalRefusalIsAskedAgainOnlyByHand() async throws {
        let data = jpeg()
        for (refusal, times) in [(PictureFailure.notFound, 1), (.unreadable, 1), (.tooLarge, 1), (.notSelected, 1), (.moved, 1), (.offline, 2), (.noAnswer, 2), (.revoked, 2), (.other("x"), 2)] {
            SentThumbnails.clear()
            let computer = Computer(), pictures = pictures(computer)
            computer.answer = { _ in throw refusal }
            for _ in 0..<2 {
                let failed = await failure { try await pictures.thumbnail(ask(), side: 400) }
                XCTAssertEqual(failed, refusal)
            }
            XCTAssertEqual(computer.asked.count, times, "\(refusal)")
            // The row has a new id since: another question.
            _ = await failure { try await pictures.thumbnail(ask(turn: "p1t0"), side: 400) }
            XCTAssertEqual(computer.asked.count, times + 1, "\(refusal)")
            computer.answer = { _ in data }
            _ = try await pictures.large(ask())
            _ = try await pictures.thumbnail(ask(), side: 400)
        }
    }

    func testAPictureLargerThanAllowedIsNotDrawn() async {
        let computer = Computer(), pictures = pictures(computer), large = jpeg(1700, 10)
        computer.answer = { _ in large }
        let failed = await failure { try await pictures.large(ask()) }
        XCTAssertEqual(failed, .unreadable)
        computer.answer = { _ in Data("no".utf8) }
        let broken = await failure { try await pictures.large(ask()) }
        XCTAssertEqual(broken, .unreadable)
    }

    // MARK: Kept

    func testAPictureIsKeptOnDiskUnderNoName() async throws {
        let folder = folder(), computer = Computer(), data = jpeg()
        computer.answer = { _ in data }
        let all = SentFiles(folder: folder)
        _ = try await pictures(computer, all).thumbnail(ask(), side: 400)
        // One without a time could be of another message after a reset.
        _ = try await pictures(computer, all).thumbnail(ask("odd.png", at: nil), side: 400)
        await all.settle()
        XCTAssertEqual(files(folder).count, 1)
        let paths = FileManager.default.subpaths(atPath: folder.path) ?? []
        XCTAssertFalse(paths.contains { $0.contains("shot") }, "\(paths)")
        SentThumbnails.clear()
        let later = SentFiles(folder: folder)
        _ = try await pictures(computer, later).thumbnail(ask(turn: "p42t7"), side: 400)
        XCTAssertEqual(computer.asked.count, 2, "from disk after a restart")
        _ = try await pictures(computer, later, of: "B").thumbnail(ask(), side: 400)
        XCTAssertEqual(computer.asked.count, 3, "not that of another computer")
        // Something sent from here writes the list anew, which clears away what it does not know.
        SentFilesOfComputer(later, computer: "A").remember("Look", [ComposerAttachment(name: "a", mimeType: "image/jpeg", data: data)], in: pixel)
        await later.settle()
        XCTAssertEqual(files(folder).count, 3)
    }

    func testForgettingAndSigningOutRemoveThePictures() async throws {
        let folder = folder(), all = SentFiles(folder: folder), computer = Computer(), data = jpeg()
        computer.answer = { _ in data }
        for id in ["A", "B", "C"] { _ = try await pictures(computer, all, of: id).thumbnail(ask(), side: 400) }
        await all.settle()
        XCTAssertEqual(files(folder).count, 3)
        all.remove(computer: "A")
        XCTAssertEqual(files(folder).count, 2)
        XCTAssertNil(pictures(computer, all).drawn(ask(), side: 400), "nor in memory")
        all.keep(only: ["B"])
        await all.settle()
        XCTAssertEqual(files(folder).count, 1)
        // One that is on its way while the user signs out does not come back.
        computer.holds = true
        let pictures = pictures(computer, all, of: "B"), late = Task { try await pictures.thumbnail(ask("late.png"), side: 400) }
        await until("asked") { computer.names.contains("late.png") }
        all.wipe()
        computer.release()
        _ = try? await late.value
        await all.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(pictures.drawn(ask("late.png"), side: 400))
    }

    func testTheOnesNotSeenForLongestGoWhenThereIsTooMuch() async throws {
        let folder = folder(), data = jpeg(), computer = Computer()
        computer.answer = { _ in data }
        let all = SentFiles(folder: folder, receivedLimit: data.count * 2), pictures = pictures(computer, all)
        for n in 0..<2 {
            _ = try await pictures.thumbnail(ask("\(n)"), side: 400)
            await all.settle()
            try await Task.sleep(for: .milliseconds(20))
        }
        // Looked at again, the first one is not the oldest any more.
        SentThumbnails.clear()
        _ = try await pictures.thumbnail(ask("0"), side: 400)
        try await Task.sleep(for: .milliseconds(20))
        _ = try await pictures.thumbnail(ask("2"), side: 400)
        await all.settle()
        XCTAssertEqual(files(folder).count, 2)
        SentThumbnails.clear()
        let before = computer.asked.count
        _ = try await pictures.thumbnail(ask("0"), side: 400)
        XCTAssertEqual(computer.asked.count, before)
        _ = try await pictures.thumbnail(ask("1"), side: 400)
        XCTAssertEqual(computer.asked.count, before + 1)
    }

    func testThumbnailsInMemoryHaveALimit() throws {
        let image = try XCTUnwrap(PictureData.image(jpeg(1200, 1200), maxSide: 1200)), bytes = image.bytesPerRow * image.height
        for n in 0..<30 {
            SentThumbnails.keep(image, "limit-\(n)", 1200)
            XCTAssertNotNil(SentThumbnails.image("limit-0", 1200), "used all the time")
        }
        let left = (0..<30).filter { SentThumbnails.image("limit-\($0)", 1200) != nil }
        XCTAssertEqual(left.count, SentThumbnails.limit / bytes)
        XCTAssertEqual(left.last, 29)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(SentThumbnails.image("limit-0", 1200))
        SentThumbnails.clear()
    }
}
