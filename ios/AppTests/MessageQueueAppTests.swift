import XCTest
@testable import Zptah
@testable import ZptahUI

/// The waiting messages on the app's real code path: `AppModel` and `LinkBackend` over a link the test controls.
@MainActor
final class MessageQueueAppTests: XCTestCase {
    private var model: AppModel!
    private var links: [FakeLink] = []
    private let server = "https://zptah.test"
    private let key = Data(repeating: 7, count: 32)

    override func setUp() async throws {
        FakeServer.reset()
        WorkerAPI.testProtocols = [FakeServer.self]
        for name in ["deviceId", "owner", "lastDesktopId", "lastHandle", "keepAlive"] { UserDefaults.standard.removeObject(forKey: name) }
        UserDefaults.standard.set(server, forKey: "baseURL")
        for account in try Keychain().accounts() { try Keychain().remove(account) }
        SessionCookie.store("cookie-1", from: server)
        FakeServer.on("GET /api/me", 200, ["user": ["id": "u1", "handle": "u1"], "recoveryAckAt": 1, "recoveryCodesLeft": 10, "recoveryOnly": false])
        FakeServer.on("POST /api/devices", 200, ["deviceId": "device-1"])
        FakeServer.on("GET /api/desktops/A", 200, ["publicKey": Base64URL.encode(key), "fingerprint": keyFingerprint(publicKey: key)])
        FakeServer.on("POST /api/desktops/A/grants", 200, ["grant": ["state": "confirmed"]])
        FakeServer.on("POST /api/auth/logout")
        links = []
        model = AppModel()
        model.makeLink = { [unowned self] config, listener in
            let link = FakeLink(config, listener)
            self.links.append(link)
            return link
        }
    }

    override func tearDown() async throws {
        model.disconnect()
        model = nil
        WorkerAPI.testProtocols = []
    }

    private func connect(_ capabilities: [String]) async -> FakeLink {
        model.switchTo(Desktop(["id": "A", "name": "Mac A"])!)
        await until("a link") { !links.isEmpty }
        let link = links.last!
        link.listener.onStatus(status: .confirmed(permission: "control"))
        await until("confirmed") { model.confirmed }
        link.listener.onState(stateJson: JSON.text(["capabilities": capabilities]))
        await until("capabilities") { model.desktopState["capabilities"] != nil }
        return link
    }

    private func frame(_ link: FakeLink, _ fields: [String: Any]) {
        var frame: [String: Any] = ["order": [String](), "turns": [String]()]
        frame.merge(fields) { _, new in new }
        link.listener.onWatchFrame(rid: link.rids.last!, frameJson: JSON.text(frame))
    }

    private let queue: [String: Any] = [
        "paused": false,
        "items": [["id": "m1", "version": "v1", "text": "Run the tests", "canEdit": true, "canRemove": true, "canSend": true]],
    ]

    private func openChat(_ link: FakeLink, _ backend: LinkBackend) async -> ChatStore {
        let chat = backend.store.page(of: ChatRef(.session, id: "s1", title: "One"))
        backend.open(chat)
        await until("watched") { !link.watches.isEmpty }
        frame(link, ["busy": true, "queue": queue])
        await until("waiting") { chat.messageQueue != nil }
        return chat
    }

    func testFramesBringTheQueueAndNullEmptiesIt() async {
        let link = await connect(["messageQueue"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = await openChat(link, backend)
        XCTAssertTrue(backend.store.offersQueue)
        XCTAssertEqual(chat.messageQueue?.messages.map(\.text), ["Run the tests"])
        frame(link, ["busy": false])
        await until("applied") { !chat.isWorking }
        XCTAssertNotNil(chat.messageQueue, "a frame that says nothing of it changes nothing")
        frame(link, ["queue": NSNull()])
        await until("emptied") { chat.messageQueue == nil }
    }

    func testAReadWithoutTheQueueKeepsItAndNullEmptiesIt() async throws {
        let link = await connect(["messageQueue"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = await openChat(link, backend)
        link.answer("conversation.read", .success(#"{"turns":[]}"#))
        try await backend.readQueue(chat)
        XCTAssertNotNil(chat.messageQueue, "the computer does not know yet")
        link.answer("conversation.read", .success(#"{"turns":[],"queue":null}"#))
        try await backend.readQueue(chat)
        XCTAssertNil(chat.messageQueue)
    }

    func testWithoutTheCapabilityNothingIsOffered() async {
        let link = await connect([])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        _ = link
        XCTAssertFalse(backend.store.offersQueue)
    }

    func testAChangeNamesTheMessageAndItsVersion() async {
        let link = await connect(["messageQueue"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = await openChat(link, backend)
        link.answer("conversation.waitingEdit", .success(#"{"sessionId":"s1","outcome":"done"}"#))
        await backend.store.changeQueued(chat.messageQueue!.messages[0], .edit("Run all tests"), in: chat)?.value
        let asked = link.requests("conversation.waitingEdit")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?.params as? [String: String], ["conversationId": "s1", "messageId": "m1", "version": "v1", "text": "Run all tests"])
        XCTAssertNil(backend.store.changes.problem)
    }

    func testStillOpeningIsTriedAgainUnderTheSameCommandId() async {
        let link = await connect(["messageQueue"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = await openChat(link, backend)
        link.script("conversation.waitingRemove", [
            .failure(LinkError.Desktop(message: "This conversation is still opening on desktop; try again", code: nil, retryAfter: nil)),
            .success(#"{"sessionId":"s1","outcome":"done"}"#),
        ])
        await backend.store.changeQueued(chat.messageQueue!.messages[0], .remove, in: chat)?.value
        XCTAssertEqual(backend.store.changes.problem?.action, "Try again")
        backend.store.changes.problem?.run?()
        await until("asked again") { link.requests("conversation.waitingRemove").count == 2 }
        let ids = link.requests("conversation.waitingRemove").map(\.commandId)
        XCTAssertNotNil(ids[0])
        XCTAssertEqual(ids[0], ids[1])
    }

    func testAfterALostAnswerTheConversationIsReadAndNothingIsSentAgain() async {
        let link = await connect(["messageQueue"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = await openChat(link, backend)
        link.answer("conversation.waitingSend", .failure(LinkError.SessionEnded))
        link.answer("conversation.read", .success(#"{"turns":[],"older":false,"queue":null}"#))
        await backend.store.changeQueued(chat.messageQueue!.messages[0], .send, in: chat)?.value
        XCTAssertEqual(link.requests("conversation.waitingSend").count, 1)
        XCTAssertEqual(link.requests("conversation.read").count, 1)
        XCTAssertNil(chat.messageQueue)
        XCTAssertEqual(backend.store.changes.problem?.title, "No longer waiting")
    }
}
