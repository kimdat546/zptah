import XCTest
@testable import Zptah
@testable import ZptahUI

/// The sessions Monos started (capability `monoSessions`) and the older pages, over a link the test controls.
@MainActor
final class MonoSessionAppTests: XCTestCase {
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

    private func card(_ id: String, mono: Bool = false, busy: Bool = false, at: Int = 1) -> [String: Any] {
        var card: [String: Any] = ["id": id, "title": id, "projectId": "p", "branch": "main", "busy": busy, "updatedAt": 1_800_000_000_000 + at * 1000]
        if mono { card["monoId"] = "m1" }
        return card
    }

    private func list(_ link: FakeLink, _ sessions: [[String: Any]], monos: [[String: Any]]?) async {
        var json: [String: Any] = ["projects": [["id": "p", "name": "web"]], "monos": [["id": "m1", "name": "Pixel"]], "sessions": sessions]
        json["monoSessions"] = monos
        link.answer("workspace.list", .success(JSON.text(json)))
        await model.refreshWorkspace()
    }

    private func page(_ ids: ClosedRange<Int>, more: Bool) -> Result<String, Error> {
        .success(JSON.text(["sessions": ids.map { card("s\($0)", mono: $0 % 2 == 0, at: -$0) }, "hasMore": more]))
    }

    func testAListWithoutTheKeyKeepsWhatIsShownAndAnEmptyOneEndsIt() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        await list(link, [card("own"), card("shown", mono: true)], monos: [card("hidden", mono: true, busy: true)])
        await until("all") { store.allSessions.map(\.id) == ["own", "shown", "hidden"] }
        XCTAssertEqual(store.sessions.map(\.id), ["own"], "Home stays as it is")
        XCTAssertEqual(model.sessions.map(\.id).sorted(), ["own", "shown"], "alerts are made from the list alone")
        XCTAssertEqual(model.hiddenSessions.map(\.busy), [true])
        await list(link, [card("new")], monos: nil)
        await until("the next list") { store.allSessions.map(\.id) == ["new", "hidden"] }
        XCTAssertEqual(model.hiddenSessions.count, 1)
        await list(link, [card("new")], monos: [])
        await until("none") { store.allSessions.map(\.id) == ["new"] }
        XCTAssertTrue(model.hiddenSessions.isEmpty)
    }

    func testWithoutTheCapabilityEverythingIsAsBefore() async {
        let link = await connect([])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        await list(link, [card("own"), card("shown", mono: true)], monos: [card("hidden", mono: true)])
        await until("the list") { backend.store.loaded }
        XCTAssertEqual(backend.store.allSessions.map(\.id), ["own"])
        link.script("sessions.list", [page(1...30, more: true), page(31...34, more: false)])
        await backend.loadOlder(backend.store.projectList[0])
        await backend.loadOlder(backend.store.projectList[0])
        XCTAssertEqual(link.requests("sessions.list").map { $0.params["offset"] as? Int }, [0, 30])
        XCTAssertEqual(link.requests("sessions.list").map { $0.params["limit"] as? Int }, [30, 30])
        XCTAssertFalse(link.requests("sessions.list").contains { $0.params["includeMonoSessions"] != nil })
        XCTAssertEqual(backend.store.olderSessions["p"]?.sessions.map(\.id), stride(from: 1, to: 35, by: 2).map { "s\($0)" })
        // One that leaves the list is gone at once, and nothing more is asked.
        await list(link, [card("next")], monos: nil)
        await until("the next list") { backend.store.allSessions.map(\.id) == ["next"] }
        XCTAssertEqual(backend.store.olderSessions["p"]?.sessions.count, 17)
        XCTAssertEqual(link.requests("sessions.list").count, 2)
        await list(link, [card("own"), card("shown", mono: true)], monos: [card("hidden", mono: true)])
        await until("the first list") { backend.store.allSessions.map(\.id) == ["own"] }
        // The computer is updated while the app is open: the same list counts now.
        link.listener.onState(stateJson: JSON.text(["capabilities": ["monoSessions"]]))
        await until("known now") { backend.store.allSessions.map(\.id) == ["own", "shown", "hidden"] }
        XCTAssertTrue(backend.store.olderSessions.isEmpty, "pages counted the other way")
    }

    func testAnOpenSessionStaysOpenWhenItLeavesTheList() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        await list(link, [], monos: [card("h1", mono: true, busy: true)])
        await until("listed") { store.monoSessions.count == 1 }
        let ref = store.monoSessions[0].chat
        store.open(ref)
        let chat = store.page(of: ref)
        store.connect(chat, on: .chat(ref))
        await until("watched") { !link.watches.isEmpty }
        XCTAssertEqual(link.watches.last?["conversationId"] as? String, "h1")
        let frame = { (busy: Bool) in link.listener.onWatchFrame(rid: link.rids.last!, frameJson: JSON.text(["order": [String](), "turns": [String](), "busy": busy])) }
        frame(true)
        await until("working") { chat.isWorking && chat.subtitle == "Working · web · main" }
        await list(link, [], monos: [])
        frame(false)
        await until("at rest") { !chat.isWorking && store.monoSessions.isEmpty && chat.subtitle == "web · main" }
        XCTAssertNil(chat.error)
        XCTAssertNil(chat.unavailable)
        XCTAssertEqual(store.path, [.chat(ref)])
        XCTAssertEqual(store.title(of: ref), "h1")
        XCTAssertEqual(link.watches.count, 1, "the same watch")
        XCTAssertTrue(link.stopped.isEmpty)
    }

    // MARK: Older pages

    /// `sessions.list` over `ids`, answered page by page as the computer does.
    private func serve(_ link: FakeLink, _ ids: [Int], _ asked: [(offset: Int, limit: Int)]) {
        link.script("sessions.list", asked.map { ask in
            let part = ids.dropFirst(ask.offset).prefix(ask.limit)
            return .success(JSON.text(["sessions": part.map { card("s\($0)", mono: $0 % 2 == 0, at: -$0) }, "hasMore": ask.offset + part.count < ids.count]))
        })
    }

    private func asked(_ link: FakeLink) -> [[Int]] {
        link.requests("sessions.list").map { [$0.params["offset"] as? Int ?? -1, $0.params["limit"] as? Int ?? -1] }
    }

    func testOlderPagesNeitherRepeatNorSkip() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        await list(link, [], monos: [])
        await until("the list") { backend.store.loaded }
        let project = backend.store.projectList[0]
        serve(link, Array(1...80), [(0, 30)])
        await backend.loadOlder(project)
        XCTAssertEqual(link.requests("sessions.list").first?.params["includeMonoSessions"] as? Bool, true)
        // A new one on top moves the rest down.
        serve(link, [0] + Array(1...80), [(25, 35)])
        await backend.loadOlder(project)
        XCTAssertEqual(backend.store.olderSessions["p"]?.sessions.map(\.id), (1...59).map { "s\($0)" })
        // Ten were deleted: the next page would start past ten rows nobody has seen.
        serve(link, Array(11...80), [(55, 35), (25, 35)])
        await backend.loadOlder(project)
        XCTAssertEqual(asked(link), [[0, 30], [25, 35], [55, 35], [25, 35]])
        let rows = backend.store.olderSessions["p"]?.sessions.map(\.id) ?? []
        XCTAssertEqual(rows.count, 80)
        XCTAssertEqual(Set(rows), Set((1...80).map { "s\($0)" }), "none twice, none missing")
        XCTAssertEqual(backend.store.olderSessions["p"]?.hasMore, false)
    }

    func testARowKeepsItsPlaceWhenItsSessionLeavesTheList() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        store.sessionFilter.project = "web"
        await list(link, [], monos: [card("s0", mono: true, busy: true, at: 5)])
        await until("the list") { store.monoSessions.count == 1 }
        serve(link, Array(1...10), [(0, 30)])
        await backend.loadOlder(store.projectList[0])
        link.hold("sessions.list")
        await list(link, [], monos: [])
        await until("left the list") { store.monoSessions.isEmpty }
        let kept = store.olderSessions["p"]?.sessions.first { $0.id == "s0" }
        XCTAssertEqual(kept?.at, Date(timeIntervalSince1970: 1_800_000_005), "in its place while the computer is asked")
        XCTAssertEqual(kept?.status, .idle, "all that runs is in the list")
        // It still exists, at rest; s3 was deleted on the computer.
        serve(link, [0, 1, 2] + Array(4...10), [(0, 100)])
        link.release("sessions.list")
        await until("read again") { store.olderSessions["p"]?.sessions.count == 10 && store.olderSessions["p"]?.sessions.contains { $0.id == "s3" } == false }
        XCTAssertEqual(store.olderSessions["p"]?.sessions.first { $0.id == "s0" }?.status, .idle)
        XCTAssertEqual(store.olderSessions["p"]?.offset, 10)
    }

    func testPagesDroppedWhileOneIsOnItsWayAreReadFromTheStart() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        store.sessionFilter.project = "web"
        await list(link, [], monos: [card("s0", mono: true, at: 5)])
        await until("the list") { store.monoSessions.count == 1 }
        let project = store.projectList[0]
        serve(link, Array(1...60), [(0, 30)])
        await backend.loadOlder(project)
        link.hold("sessions.list")
        let next = Task { await backend.loadOlder(project) }
        await until("asked") { link.requests("sessions.list").count == 2 }
        // Another project is on screen when a session leaves the list.
        store.sessionFilter.project = "other"
        await list(link, [], monos: [])
        await until("dropped") { store.olderSessions["p"] == nil }
        serve(link, Array(1...60), [(25, 35)])
        link.release("sessions.list")
        await next.value
        XCTAssertNil(store.olderSessions["p"], "a page without those before it would hide a gap")
        store.sessionFilter.project = "web"
        serve(link, Array(1...60), [(0, 30)])
        await backend.loadOlder(project)
        XCTAssertEqual(store.olderSessions["p"]?.sessions.map(\.id), (1...30).map { "s\($0)" })
    }

    func testAFailedReadIsMadeUpForWithTheNextList() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        store.sessionFilter.project = "web"
        await list(link, [], monos: [card("s0", mono: true, at: 5)])
        await until("the list") { store.monoSessions.count == 1 }
        serve(link, Array(1...3), [(0, 30)])
        await backend.loadOlder(store.projectList[0])
        link.script("sessions.list", [.failure(LinkError.Desktop(message: "Not now", code: nil, retryAfter: nil))])
        await list(link, [], monos: [])
        await until("failed") { backend.rereadDue == ["p"] }
        XCTAssertEqual(store.olderSessions["p"]?.sessions.count, 4)
        // The same list again: s0 was deleted.
        serve(link, Array(1...3), [(0, 100)])
        await model.refreshWorkspace()
        await until("made up for") { store.olderSessions["p"]?.sessions.map(\.id) == ["s1", "s2", "s3"] }
    }

    func testASessionThatLeftBeforeTheFirstPageLeavesNothingBehind() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        store.sessionFilter.project = "web"
        await list(link, [], monos: [card("s0", mono: true, at: 5)])
        await until("the list") { store.monoSessions.count == 1 }
        link.script("sessions.list", [.failure(LinkError.Desktop(message: "Not now", code: nil, retryAfter: nil))])
        await backend.loadOlder(store.projectList[0])
        await list(link, [], monos: [])
        await until("left") { store.monoSessions.isEmpty }
        serve(link, Array(1...3), [(0, 30)])
        await backend.loadOlder(store.projectList[0])
        XCTAssertEqual(store.olderSessions["p"]?.sessions.map(\.id), ["s1", "s2", "s3"])
    }

    func testAFailedPageIsSaidAndTriedAgain() async {
        let link = await connect(["monoSessions"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        await list(link, [], monos: [])
        await until("the list") { backend.store.loaded }
        link.script("sessions.list", [.failure(LinkError.Desktop(message: "Not now", code: nil, retryAfter: nil)), page(1...3, more: false)])
        await backend.loadOlder(backend.store.projectList[0])
        XCTAssertEqual(backend.store.olderSessions["p"]?.failed, true)
        XCTAssertEqual(backend.store.olderSessions["p"]?.loading, false)
        await backend.loadOlder(backend.store.projectList[0])
        XCTAssertEqual(backend.store.olderSessions["p"]?.failed, false)
        XCTAssertEqual(backend.store.olderSessions["p"]?.sessions.map(\.id), ["s1", "s2", "s3"])
    }
}
