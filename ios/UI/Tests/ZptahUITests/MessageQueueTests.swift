import XCTest
@testable import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// The messages waiting on the computer: what each change says, and that typed words are not lost. Invented names.
@MainActor
final class MessageQueueTests: XCTestCase {
    private var backend = SampleBackend(delay: .zero)
    private var store: AppStore { backend.store }
    private var chat = ChatStore(Samples.pixel)

    override func setUp() async throws {
        backend = SampleBackend(delay: .zero)
        store.changes.slowAfter = .seconds(30)
        chat = ChatStore(Samples.pixel)
        backend.sampleQueues[chat.ref] = Samples.followUps
        chat.messageQueue = Samples.followUps
    }

    private var first: MessageQueue.Message { chat.messageQueue!.messages[0] }

    private func edit(_ text: String) {
        chat.queueEdit = QueueEdit(messageId: first.id, version: first.version, original: first.text, text: text)
    }

    func testTheWireQueueIsReadAsSent() {
        let queue = Wire.queue([
            "paused": true,
            "items": [
                ["id": "m", "version": "v", "text": "Hi", "attachments": [["name": "a.png", "kind": "image"]], "failed": true, "canEdit": false, "canRemove": true, "canSend": true],
                ["text": "no id"],
            ],
        ])
        XCTAssertEqual(queue, MessageQueue(paused: true, messages: [
            .init(id: "m", version: "v", text: "Hi", files: [.init(name: "a.png", isPicture: true)], failed: true, canEdit: false, canRemove: true, canSend: true),
        ]))
        XCTAssertNil(Wire.queue(["paused": false, "items": [[String: Any]]()]))
    }

    func testASavedEditIsDone() async {
        edit("New words")
        await store.changeQueued(first, .edit("New words"), in: chat)?.value
        XCTAssertEqual(first.text, "New words")
        XCTAssertNil(chat.queueEdit)
        XCTAssertNil(store.changes.problem)
    }

    func testEveryOtherOutcomeIsSaidAndKeepsTheWords() async {
        for (outcome, title) in [
            (QueueOutcome.changed, "The message changed on Studio Mac"), (.alreadySent, "Already sent"), (.gone, "No longer waiting"), (.unavailable, "Studio Mac can't do that now"),
        ] {
            backend.sampleQueues[chat.ref] = Samples.followUps
            chat.messageQueue = Samples.followUps
            backend.sampleQueueOutcomes = [outcome]
            edit("Typed")
            await store.changeQueued(first, .edit("Typed"), in: chat)?.value
            XCTAssertEqual(store.changes.problem?.title, title)
            XCTAssertTrue(store.changes.problem?.message.hasSuffix("Your text is kept.") == true, title)
            XCTAssertEqual(chat.queueEdit?.text, "Typed", title)
            XCTAssertEqual(chat.queueEdit?.messageId, "q1", "never moved to another message")
        }
    }

    func testARefusedChangeCanBeTriedAgain() async {
        backend.sampleAnswers = [.refuse]
        await store.changeQueued(first, .remove, in: chat)?.value
        XCTAssertEqual(store.changes.problem?.title, "The message was not deleted")
        XCTAssertEqual(store.changes.problem?.action, "Try again")
        XCTAssertEqual(chat.messageQueue?.messages.count, 2)
    }

    func testALostEditThatWasSavedIsASuccess() async {
        backend.sampleAnswers = [.lostButDone]
        edit("New words")
        await store.changeQueued(first, .edit("New words"), in: chat)?.value
        XCTAssertNil(store.changes.problem)
        XCTAssertNil(chat.queueEdit)
        XCTAssertEqual(first.text, "New words")
    }

    func testALostChangeThatWasNotDoneIsNotSentAgainByItself() async {
        backend.sampleAnswers = [.lost]
        await store.changeQueued(first, .remove, in: chat)?.value
        XCTAssertEqual(backend.sampleAsked, 1)
        XCTAssertEqual(chat.messageQueue?.messages.count, 2)
        XCTAssertEqual(store.changes.problem?.action, "Try again")
    }

    func testALostDeleteIsReadBeforeAnythingIsSaid() async {
        backend.sampleAnswers = [.lostButDone]
        await store.changeQueued(first, .remove, in: chat)?.value
        XCTAssertEqual(store.changes.problem?.title, "No longer waiting")
        XCTAssertNil(store.changes.problem?.action)
        XCTAssertEqual(chat.messageQueue?.messages.map(\.id), ["q2"])
    }

    func testWithoutAnAnswerToTheReadNothingIsClaimed() async {
        backend.sampleAnswers = [.silent]
        await store.changeQueued(first, .send, in: chat)?.value
        XCTAssertEqual(store.changes.problem?.title, "Could not confirm the change")
        XCTAssertEqual(store.changes.problem?.action, "Check again")
        XCTAssertEqual(backend.sampleAsked, 1)
    }

    func testAHalfWrittenEditOutlivesTheApp() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = WritingDisk(folder: folder)
        let shelf = WritingShelf(disk: disk, computer: "A")
        let written = QueueEdit(messageId: "q1", version: "1", original: "old", text: "half")
        shelf.writing(Samples.pixel).queueEdit = written
        shelf.save()
        XCTAssertEqual(WritingShelf(disk: disk, computer: "A").writing(Samples.pixel).queueEdit, written)
    }
}
