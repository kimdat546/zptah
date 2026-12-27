import XCTest
@testable import Zptah
import ZptahUI

/// The real link against a computer that says how work ended (hhoangg/zptah#357), and one that does not.
@MainActor
final class HonestResultsAppTests: XCTestCase {
    private let server = "https://zptah.test"
    private let key = Data(repeating: 7, count: 32)
    private var links: [FakeLink] = []
    private var model: AppModel!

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
        model.gitPollDelay = .zero
    }

    override func tearDown() async throws {
        model.disconnect()
        model = nil
        WorkerAPI.testProtocols = []
    }

    private func connect() async -> FakeLink {
        model.switchTo(Desktop(["id": "A", "name": "Mac A"])!)
        await until("a link") { !self.links.isEmpty }
        let link = links.last!
        link.listener.onStatus(status: .confirmed(permission: "control"))
        await until("confirmed") { self.model.confirmed }
        return link
    }

    private let gone = LinkError.SessionEnded

    private func move(_ link: FakeLink, _ backend: LinkBackend) async -> String? {
        do {
            try await backend.moveToCloud(session: "s1", kind: "sandbox")
            return nil
        } catch { return error.localizedDescription }
    }

    func testAMoveWhoseAnswerWasLostIsReadAndNotAskedTwice() async {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("cloud.moveToCloud", .failure(gone))
        link.answer("conversation.read", .success(#"{"turns":[],"move":{"direction":"toCloud","state":"running","step":"push"}}"#))
        let failed = await move(link, backend)
        XCTAssertNil(failed, "it runs")
        XCTAssertEqual(link.requests("cloud.moveToCloud").count, 1)
    }

    func testWithoutTheFieldOrWithoutAMoveTheAnswerStaysUnknown() async {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("cloud.moveToCloud", .failure(gone))
        for reply in [#"{"turns":[]}"#, #"{"turns":[],"move":null}"#] {
            link.answer("conversation.read", .success(reply))
            let failed = await move(link, backend)
            XCTAssertNotNil(failed, reply)
        }
        let ids = link.requests("cloud.moveToCloud").map(\.commandId)
        XCTAssertEqual(ids[0], ids[1], "tried again under its first id")
    }

    func testAMoveThatFailedMeanwhileSaysSoAndIsNewNextTime() async {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("cloud.moveToCloud", .failure(gone))
        let now = Int(Date().timeIntervalSince1970 * 1000)
        link.answer("conversation.read", .success(#"{"turns":[],"move":{"direction":"toCloud","state":"failed","error":"No room","at":\#(now)}}"#))
        let failed = await move(link, backend)
        XCTAssertEqual(failed, "The move failed: No room")
        _ = await move(link, backend)
        let ids = link.requests("cloud.moveToCloud").map(\.commandId)
        XCTAssertNotEqual(ids[0], ids[1])
    }

    func testARepeatedVaultRemoveKeepsItsIdWithANewTicket() async throws {
        let link = await connect()
        link.answer("vault.remove", .failure(gone))
        for ticket in ["one", "two"] { _ = try? await model.request("vault.remove", ["name": "Shop", "ticket": ticket]) }
        let sent = link.requests("vault.remove")
        XCTAssertEqual(sent.map { $0.params["ticket"] as? String }, ["one", "two"])
        XCTAssertNotNil(sent[0].commandId)
        XCTAssertEqual(sent[0].commandId, sent[1].commandId)
    }

    func testAWakeSendTheComputerDroppedIsMarkedNotSent() async throws {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let chat = ChatStore(ChatRef(.session, id: "s1", title: "S"))
        backend.open(chat)
        defer { backend.close(chat) }
        await until("watched") { !link.rids.isEmpty }
        try await backend.send(OutgoingMessage(text: "Ship it", wake: true), to: chat)
        let command = try XCTUnwrap(link.requests("conversation.send").first?.commandId)
        XCTAssertEqual(chat.sendingCommandId, command)
        var held = UnsentMessage(text: "Ship it", problems: [])
        held.wake = true
        held.lost = true
        held.commandId = command
        chat.unsent = held
        link.listener.onWatchFrame(rid: link.rids[0], frameJson: JSON.text(["order": [] as [Any], "busy": false,
                                                                           "move": ["direction": "toLocal", "state": "running"],
                                                                           "unsent": ["commandId": command, "at": 1, "reason": "not_loaded", "error": "x"]]))
        await until("marked") { chat.unsent?.problems.first?.message.contains("did not load") == true }
        XCTAssertEqual(chat.unsent?.text, "Ship it")
        XCTAssertEqual(chat.unsent?.wake, false)
        await until("the move is shown") { chat.moveReport?.state == .running }
    }

    func testADenialInTheStateEndsTheWait() async {
        let link = await connect()
        link.listener.onStatus(status: .confirmed(permission: "read"))
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.listener.onState(stateJson: JSON.text(["state": "confirmed", "permission": "read", "requestDenied": "control"]))
        await until("denied") { backend.store.controlAsk == .denied }
    }

    func testABusyInstanceStartsNoSessionAndSaysWhy() async {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("session.start", .failure(LinkError.Desktop(message: "busy", code: "instance_busy", retryAfter: nil)))
        do {
            _ = try await backend.start(NewSessionDraft(projectId: "p1"))
            XCTFail("started")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Nothing was started"), error.localizedDescription)
        }
        XCTAssertEqual(link.requests("session.start").count, 1)
    }
}
