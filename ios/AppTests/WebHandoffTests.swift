import XCTest
import ZptahUI
@testable import Zptah

/// The passkey steps over the server's page (web/docs/app-handoff.md), with a server, a page and a computer the test controls.
@MainActor
final class WebHandoffTests: XCTestCase {
    private var model: AppModel!
    private var link: FakeLink?
    private var pages: [URL] = []
    private let server = "https://zptah.test"
    private let request = String(repeating: "r", count: 43)
    private let code = String(repeating: "c", count: 43)
    private let key = Data(repeating: 7, count: 32)

    override func setUp() async throws {
        FakeServer.reset()
        WorkerAPI.testProtocols = [FakeServer.self]
        for name in ["deviceId", "owner", "lastDesktopId", "lastHandle", "keepAlive"] { UserDefaults.standard.removeObject(forKey: name) }
        UserDefaults.standard.set(server, forKey: "baseURL")
        for account in try Keychain().accounts() { try Keychain().remove(account) }
        SessionCookie.clear(for: server)
        FakeServer.on("GET /api/auth/app", 200, ["enabled": true])
        FakeServer.on("POST /api/auth/app/start", 200, ["request": request, "expiresAt": 1])
        FakeServer.on("POST /api/auth/app/exchange", json: ["user": ["id": "u1", "handle": "u1"]], headers: ["Set-Cookie": "\(WorkerAPI.cookieName)=cookie-web; HttpOnly; Secure; Path=/; SameSite=Strict; Max-Age=100"])
        FakeServer.on("POST /api/app/actions/start", 200, ["request": request, "expiresAt": 1])
        FakeServer.on("POST /api/app/actions/exchange", 200, ["action": "x", "ticket": "ticket-1", "expiresAt": 1])
        FakeServer.on("GET /api/me", 200, ["user": ["id": "u1", "handle": "u1"], "recoveryAckAt": 1, "recoveryCodesLeft": 10, "recoveryOnly": false])
        FakeServer.on("POST /api/devices", 200, ["deviceId": "device-1"])
        FakeServer.on("GET /api/desktops", 200, ["desktops": [["id": "A", "name": "Mac A"]]])
        FakeServer.on("GET /api/desktops/A", 200, ["publicKey": Base64URL.encode(key), "fingerprint": keyFingerprint(publicKey: key)])
        FakeServer.on("POST /api/desktops/A/grants", 200, ["grant": ["state": "confirmed"]])
        FakeServer.on("POST /api/auth/logout")
        pages = []
        model = AppModel()
        model.makeLink = { [unowned self] config, listener in
            let link = FakeLink(config, listener)
            self.link = link
            return link
        }
        page { "code=\(self.code)&state=\($0)" }
    }

    override func tearDown() async throws {
        model.disconnect()
        model = nil
        WorkerAPI.testProtocols = []
        SessionCookie.clear(for: server)
    }

    /// The page answers with this query, given the state of the attempt.
    private func page(_ query: @escaping (String) -> String) {
        model.webHandoff.show = { [unowned self] url in
            pages.append(url)
            return URL(string: "zptah://app-handoff?\(query(fragment(url)["s"] ?? ""))")!
        }
    }

    private func fragment(_ url: URL) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    private func body(_ route: String) -> [String: Any] { FakeServer.calls(route).last?.body ?? [:] }

    // MARK: Sign-in

    func testSignsInThroughThePageAndProvesItWithTheVerifier() async {
        await model.signIn()
        XCTAssertTrue(model.signedIn)
        XCTAssertNil(model.signInProblem)
        XCTAssertEqual(model.api.cookie, "cookie-web")
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].host, "zptah.test")
        XCTAssertEqual(pages[0].path, "/authorize")
        XCTAssertNil(pages[0].query, "nothing a server or a log would see")
        XCTAssertEqual(fragment(pages[0])["r"], request)

        let sent = body("POST /api/auth/app/exchange")
        XCTAssertEqual(sent["request"] as? String, request)
        XCTAssertEqual(sent["code"] as? String, code)
        let verifier = sent["verifier"] as? String ?? ""
        XCTAssertEqual(verifier.count, 43)
        XCTAssertEqual(body("POST /api/auth/app/start")["challenge"] as? String, WebHandoff.challenge(of: verifier))
        XCTAssertFalse(pages[0].absoluteString.contains(verifier))
        XCTAssertEqual(model.prefs.deviceId, "device-1")
    }

    func testEveryAttemptHasItsOwnVerifierAndState() async {
        await model.signIn()
        let first = body("POST /api/auth/app/exchange")["verifier"] as? String
        await model.signIn()
        XCTAssertNotEqual(first, body("POST /api/auth/app/exchange")["verifier"] as? String)
        XCTAssertNotEqual(fragment(pages[0])["s"], fragment(pages[1])["s"])
    }

    /// RFC 7636, appendix B.
    func testTheChallengeIsPKCES256() {
        XCTAssertEqual(WebHandoff.challenge(of: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testOnlyTheExactAnswerOfThisAttemptCounts() {
        let state = String(repeating: "s", count: 43)
        let good = "zptah://app-handoff?code=\(code)&state=\(state)"
        XCTAssertEqual(try WebHandoff.code(from: URL(string: good)!, state: state), code)
        for bad in ["zptah://app-handoff?code=\(code)&state=\(code)", "zptah://app-handoff?code=\(code)", "zptah://app-handoff?state=\(state)",
                    "zptah://other?code=\(code)&state=\(state)", "zptah://app-handoff/x?code=\(code)&state=\(state)", "https://app-handoff?code=\(code)&state=\(state)",
                    "zptah://me@app-handoff?code=\(code)&state=\(state)", good + "#x", good + "&code=\(code)", "zptah://app-handoff?code=short&state=\(state)"] {
            XCTAssertThrowsError(try WebHandoff.code(from: URL(string: bad)!, state: state), bad)
        }
    }

    func testAnAnswerWithAnotherStateIsNotExchanged() async {
        page { _ in "code=\(self.code)&state=\(String(repeating: "x", count: 43))" }
        await model.signIn()
        XCTAssertFalse(model.signedIn)
        XCTAssertNotNil(model.signInProblem)
        XCTAssertTrue(FakeServer.calls("POST /api/auth/app/exchange").isEmpty)
    }

    func testAnAnswerOpenedAsALinkDoesNothing() async {
        model.handle(url: URL(string: "zptah://app-handoff?code=\(code)&state=\(code)")!)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(model.signedIn)
        XCTAssertTrue(FakeServer.calls("POST /api/auth/app/exchange").isEmpty)
    }

    func testCancellingSaysSoAndCanBeTriedAgain() async {
        page { "error=cancelled&state=\($0)" }
        await model.signIn()
        XCTAssertEqual(model.signInProblem, .cancelled)
        XCTAssertTrue(FakeServer.calls("POST /api/auth/app/exchange").isEmpty)
        page { "code=\(self.code)&state=\($0)" }
        await model.signIn()
        XCTAssertTrue(model.signedIn)
    }

    func testAnExpiredCodeIsExplained() async {
        FakeServer.refuse("POST /api/auth/app/exchange", 404, "not_found")
        await model.signIn()
        XCTAssertEqual(model.signInProblem, .other("The confirmation expired. Try again."))
        XCTAssertNil(model.api.cookie)
    }

    func testAServerWithoutThePageIsNotAskedToStart() async {
        FakeServer.refuse("GET /api/auth/app", 404, "not_found")
        FakeServer.refuse("POST /api/auth/login/options", 429, "rate_limited")
        await model.signIn()
        XCTAssertEqual(model.handoff, false)
        XCTAssertTrue(pages.isEmpty)
        XCTAssertTrue(FakeServer.calls("POST /api/auth/app/start").isEmpty)
        XCTAssertEqual(FakeServer.calls("POST /api/auth/login/options").count, 1, "the app's own passkey, as before")
    }

    func testAnotherServerIsAskedAgain() async {
        await model.checkHandoff()
        XCTAssertEqual(model.handoff, true)
        FakeServer.refuse("GET /api/auth/app", 404, "not_found")
        await model.switchServer(to: "https://other.test")
        XCTAssertEqual(model.handoff, false)
    }

    func testAServerAddressMayBeTypedWithoutItsScheme() {
        XCTAssertEqual(Preferences.normalized(" zptah.example.com "), "https://zptah.example.com")
        XCTAssertEqual(Preferences.normalized("https://user:pw@zptah.example.com/login#x"), "https://zptah.example.com")
        XCTAssertEqual(Preferences.normalized("http://localhost:8787"), "http://localhost:8787")
        XCTAssertNil(Preferences.normalized("http://zptah.example.com"))
        XCTAssertNil(Preferences.normalized(""))
    }

    func testFewRecoveryCodesDoNotLockThisSessionOut() async {
        FakeServer.on("GET /api/me", 200, ["user": ["id": "u1", "handle": "u1"], "recoveryAckAt": 1, "recoveryCodesLeft": 1, "recoveryOnly": false])
        await model.signIn()
        XCTAssertTrue(model.needsCodes)
        model.codesLater = true
        await model.loadDesktops()
        XCTAssertFalse(model.needsCodes)
        model.clearAccount()
        XCTAssertFalse(model.codesLater, "another account is asked")
    }

    // MARK: Actions

    private func connect(_ permission: String = "control", capabilities: [String] = ["monoFullAccess"]) async -> LinkBackend {
        await model.signIn()
        model.switchTo(Desktop(["id": "A", "name": "Mac A"])!)
        await until("a link") { self.link != nil }
        link?.listener.onState(stateJson: JSON.text(["capabilities": capabilities]))
        link?.listener.onStatus(status: .confirmed(permission: permission))
        await until("confirmed") { self.model.confirmed && !self.model.desktopState.isEmpty }
        return LinkBackend(model: model)
    }

    private var adding: PhoneSelection {
        PhoneSelection(projects: [], monos: [.init(id: "ref-1", name: "Ops", shared: false, picked: true)], grantedProjects: [], grantedMonos: [])
    }

    func testAddingAMonoSendsATicketForThisPhoneAndComputer() async throws {
        let backend = await connect()
        defer { backend.close() }
        XCTAssertTrue(backend.canWiden)
        try await backend.save(adding)
        let start = body("POST /api/app/actions/start")
        XCTAssertEqual(start["action"] as? String, "selection-widen")
        XCTAssertEqual(start["desktopId"] as? String, "A")
        XCTAssertEqual(start["deviceId"] as? String, "device-1")
        XCTAssertNil(start["monoId"])
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").last?.cookie, "\(WorkerAPI.cookieName)=cookie-web")
        let sent = link?.requests("device.selection").last?.params ?? [:]
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
        XCTAssertEqual(sent["addMonos"] as? [String], ["ref-1"])
    }

    func testTakingAwayAsksForNothing() async throws {
        let backend = await connect()
        defer { backend.close() }
        try await backend.save(PhoneSelection(projects: [], monos: [.init(id: "m1", name: "Ops", shared: true, picked: false)], grantedProjects: [], grantedMonos: ["m1"]))
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)
        XCTAssertNil(link?.requests("device.selection").last?.params["ticket"])
    }

    func testAReadOnlyPhoneOrAServerWithoutThePageCannotAdd() async {
        let backend = await connect("read", capabilities: [])
        defer { backend.close() }
        XCTAssertFalse(backend.canWiden)
        XCTAssertTrue(backend.addsElsewhere.contains("read only"))
        XCTAssertNotNil(backend.fullAccessElsewhere)
        do { try await backend.save(adding); XCTFail("added") } catch {}
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)
        XCTAssertTrue(link?.requests("device.selection").isEmpty ?? true)

        link?.listener.onStatus(status: .confirmed(permission: "control"))
        await until("control") { self.model.canControl }
        XCTAssertTrue(backend.canWiden)
        model.handoff = false
        XCTAssertFalse(backend.canWiden)
    }

    func testFullAccessIsForThatMonoOnlyAndNeedsTheComputersWord() async throws {
        let backend = await connect()
        defer { backend.close() }
        XCTAssertNil(backend.fullAccessElsewhere)
        XCTAssertFalse(backend.canUsePasskey, "reset and the browser stay on the computer")
        try await backend.turnOnFullAccess(mono: "m1")
        let start = body("POST /api/app/actions/start")
        XCTAssertEqual(start["action"] as? String, "mono-full-access")
        XCTAssertEqual(start["monoId"] as? String, "m1")
        XCTAssertEqual(fragment(pages.last!)["n"], "Mono")
        let sent = link?.requests("session.configure").last?.params ?? [:]
        XCTAssertEqual(sent["conversationId"] as? String, "mono:m1")
        XCTAssertEqual(sent["runtimeMode"] as? String, "full-access")
        XCTAssertEqual(sent["confirmFullAccess"] as? Bool, true)
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")

        link?.listener.onState(stateJson: JSON.text(["capabilities": ["other"]]))
        await until("older computer") { (self.model.desktopState["capabilities"] as? [String]) == ["other"] }
        XCTAssertNotNil(backend.fullAccessElsewhere)
    }

    func testACancelledPageChangesNothingOnTheComputer() async {
        let backend = await connect()
        defer { backend.close() }
        page { "error=cancelled&state=\($0)" }
        do { try await backend.turnOnFullAccess(mono: "m1"); XCTFail("turned on") } catch { XCTAssertEqual((error as? SendRefused)?.code, "cancelled") }
        XCTAssertTrue(link?.requests("session.configure").isEmpty ?? false)
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/exchange").isEmpty)
    }

    func testATicketIsDroppedWhenTheComputerWasLeftMeanwhile() async {
        let backend = await connect()
        defer { backend.close() }
        model.webHandoff.show = { [unowned self] url in
            model.switchTo(nil)
            return URL(string: "zptah://app-handoff?code=\(code)&state=\(fragment(url)["s"] ?? "")")!
        }
        do { try await backend.save(adding); XCTFail("sent") } catch {}
        XCTAssertTrue(link?.requests("device.selection").isEmpty ?? false)
    }

    func testAMonosNameIsWrittenSafelyIntoTheAddress() {
        let url = WebHandoff.page(server: server, request: request, state: code, name: "A&s=x#é y")!
        XCTAssertEqual(fragment(url)["n"], "A&s=x#é y")
        XCTAssertEqual(fragment(url)["s"], code)
    }
}
