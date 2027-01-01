import XCTest
@testable import ZptahUI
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
    private static let features = ["mono-reset", "mono-delete", "mono-browser", "device-confirm", "vault", "vault-reveal"]

    override func setUp() async throws {
        FakeServer.reset()
        WorkerAPI.testProtocols = [FakeServer.self]
        for name in ["deviceId", "owner", "lastDesktopId", "lastHandle", "keepAlive"] { UserDefaults.standard.removeObject(forKey: name) }
        UserDefaults.standard.set(server, forKey: "baseURL")
        for account in try Keychain().accounts() { try Keychain().remove(account) }
        SessionCookie.clear(for: server)
        FakeServer.on("GET /api/auth/app", 200, ["enabled": true, "features": Self.features])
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
            // The ticket is for the action that was started, as the server gives it.
            FakeServer.on("POST /api/app/actions/exchange", 200, ["action": body("POST /api/app/actions/start")["action"] ?? "", "ticket": "ticket-1", "expiresAt": 1])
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

    private func refused(_ code: String? = nil, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("went through", file: file, line: line) } catch {
            if let code { XCTAssertEqual((error as? SendRefused)?.code, code, file: file, line: line) }
        }
    }

    private func turns(_ ids: String...) -> Result<String, Error> { .success(JSON.text(["turns": ids.map { ["id": $0, "items": []] as [String: Any] }])) }

    // MARK: Reset

    func testResetNamesTheChoiceAboutTheSessionFiles() async throws {
        let backend = await connect(capabilities: ["monoReset"])
        defer { backend.close() }
        XCTAssertTrue(backend.offersReset)
        XCTAssertNil(backend.resetElsewhere)
        for (files, action) in [(false, "mono-reset"), (true, "mono-reset-files")] {
            try await backend.reset(mono: "m1", deleteFiles: files)
            let start = body("POST /api/app/actions/start")
            XCTAssertEqual(start["action"] as? String, action)
            XCTAssertEqual(start["monoId"] as? String, "m1")
            let sent = link?.requests("mono.reset").last?.params ?? [:]
            XCTAssertEqual(sent["monoId"] as? String, "m1")
            XCTAssertEqual(sent["deleteFiles"] as? Bool, files)
            XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
        }
    }

    func testAServerThatDoesNotTakeAResetIsNotAsked() async {
        FakeServer.on("GET /api/auth/app", 200, ["enabled": true])
        let backend = await connect(capabilities: ["monoReset"])
        defer { backend.close() }
        XCTAssertEqual(model.handoff, true)
        XCTAssertNotNil(backend.resetElsewhere)
        await refused { try await backend.reset(mono: "m1", deleteFiles: false) }
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)
        XCTAssertTrue(link?.requests("mono.reset").isEmpty ?? false)
    }

    func testACancelledOrUnreachableConfirmationResetsNothing() async {
        let backend = await connect(capabilities: ["monoReset"])
        defer { backend.close() }
        page { "error=cancelled&state=\($0)" }
        await refused("cancelled") { try await backend.reset(mono: "m1", deleteFiles: true) }
        // The page itself could not be reached: nothing went to the computer, so nothing is unknown.
        model.webHandoff.show = { _ in throw URLError(.networkConnectionLost) }
        await refused("no_ticket") { try await backend.reset(mono: "m1", deleteFiles: true) }
        XCTAssertTrue(link?.requests("mono.reset").isEmpty ?? false)
    }

    func testAfterALostAnswerTheChatSaysWhetherItWasReset() async throws {
        let backend = await connect(capabilities: ["monoReset"])
        defer { backend.close() }
        link?.answer("mono.reset", .failure(LinkError.SessionEnded))
        link?.answer("conversation.read", turns("t1", "t2"))
        await refused("timeout") { try await backend.reset(mono: "m1", deleteFiles: false) }
        await refused { _ = try await backend.wasReset(mono: "m1") }
        // A heartbeat may have written into the fresh chat already.
        link?.answer("conversation.read", turns("t9"))
        let gone = try await backend.wasReset(mono: "m1")
        XCTAssertTrue(gone)
        XCTAssertEqual(link?.requests("mono.reset").count, 1, "never sent again by itself")
        // A chat that was empty before cannot tell.
        link?.answer("conversation.read", turns())
        await refused("timeout") { try await backend.reset(mono: "m1", deleteFiles: false) }
        await refused { _ = try await backend.wasReset(mono: "m1") }
    }

    // MARK: Delete

    private let gone: Result<String, Error> = .failure(LinkError.Desktop(message: "Mono is no longer available", code: nil, retryAfter: nil))

    func testDeletingSendsATicketForThatMonoAndNeedsTheComputersWord() async throws {
        let backend = await connect(capabilities: ["monoDelete"])
        defer { backend.close() }
        XCTAssertTrue(backend.offersDelete)
        XCTAssertNil(backend.deleteElsewhere)
        try await backend.delete(mono: "m1")
        XCTAssertEqual(body("POST /api/app/actions/start")["action"] as? String, "mono-delete")
        XCTAssertEqual(body("POST /api/app/actions/start")["monoId"] as? String, "m1")
        let sent = link?.requests("mono.delete").last?.params ?? [:]
        XCTAssertEqual(sent["monoId"] as? String, "m1")
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")

        link?.listener.onState(stateJson: JSON.text(["capabilities": ["monoReset"]]))
        await until("a computer without it") { !backend.offersDelete }
        await refused { try await backend.delete(mono: "m2") }
        XCTAssertEqual(link?.requests("mono.delete").count, 1)
    }

    func testAServerThatDoesNotTakeADeleteOrACancelledPageDeletesNothing() async {
        let backend = await connect(capabilities: ["monoDelete"])
        defer { backend.close() }
        page { "error=cancelled&state=\($0)" }
        await refused("cancelled") { try await backend.delete(mono: "m1") }
        model.handoffFeatures = ["mono-reset"]
        XCTAssertNotNil(backend.deleteElsewhere)
        await refused { try await backend.delete(mono: "m1") }
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").count, 1)
        XCTAssertTrue(link?.requests("mono.delete").isEmpty ?? false)
    }

    func testAfterAnyErrorTheComputerSaysWhetherTheMonoIsGone() async throws {
        let backend = await connect(capabilities: ["monoDelete"])
        defer { backend.close() }
        // Refused and still there: the computer's own reason.
        link?.answer("mono.delete", .failure(LinkError.Desktop(message: "This Mono is being reset", code: "busy", retryAfter: nil)))
        await refused("busy") { try await backend.delete(mono: "m1") }
        // Refused, and nobody can say: unknown, not refused.
        link?.answer("mono.profile", .failure(LinkError.Desktop(message: "Not selected", code: "not_selected", retryAfter: nil)))
        await refused("timeout") { try await backend.delete(mono: "m1") }
        // An error, but the Mono is gone: deleted.
        link?.answer("mono.profile", gone)
        link?.answer("workspace.list", .success(JSON.text(["monos": [["id": "m1", "name": "Ops"]]])))
        let listed = try await backend.isGone(mono: "m1")
        XCTAssertFalse(listed, "the list still has it: its Monos were not loaded")
        link?.answer("workspace.list", .success(#"{"monos":[]}"#))
        await refused { _ = try await backend.isGone(mono: "m1") }
        link?.answer("workspace.list", .success(JSON.text(["monos": [["id": "m9", "name": "Other"]]])))
        try await backend.delete(mono: "m1")
        // The answer was lost: the shared check asks.
        link?.answer("mono.delete", .failure(LinkError.SessionEnded))
        await refused("timeout") { try await backend.delete(mono: "m2") }
        XCTAssertFalse(backend.deletedMonos.contains("m2"))
        let isGone = try await backend.isGone(mono: "m2")
        XCTAssertTrue(isGone)
        XCTAssertEqual(backend.deletedMonos, ["m1", "m2"])
        XCTAssertEqual(link?.requests("mono.delete").count, 4, "each one asked for by hand")
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").count, 4, "each with its own passkey")
    }

    func testADeletedMonoDoesNotComeBackFromAnOlderList() async throws {
        let backend = await connect(capabilities: ["monoDelete"])
        defer { backend.close() }
        let list = JSON.text(["monos": [["id": "m1", "name": "Ops"], ["id": "m2", "name": "Scout"]]])
        link?.answer("workspace.list", .success(list))
        await backend.refresh()
        await until("the list") { backend.store.monos.count == 2 }
        // The next list is newer in one thing and still has the deleted one.
        link?.answer("workspace.list", .success(JSON.text(["monos": [["id": "m1", "name": "Ops"], ["id": "m2", "name": "Scout 2"]]])))
        try await backend.delete(mono: "m1")
        await until("the new list, without it") { backend.store.monos.map(\.name) == ["Scout 2"] }
    }

    // MARK: Browser

    private func browser(_ over: [String: Any] = [:], setupAllowed: Bool = true) -> Result<String, Error> {
        let setting: [String: Any] = ["enabled": true, "profileId": "p1", "profileName": "Ops only", "trust": "read-only", "blockedOrigins": ["https://a.example"], "allowedOrigins": ["https://b.example"]]
        return .success(JSON.text(["setting": setting.merging(over) { $1 }, "profiles": [["id": "p1", "name": "Ops only"], ["id": "p2", "name": "Shop"]], "setupAllowed": setupAllowed, "fullAutoWarning": "Careful"]))
    }

    func testEveryRaiseOfTheBrowserIsConfirmedAsItself() async throws {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        XCTAssertNil(backend.browserElsewhere)
        link?.answer("mono.browserSettings", browser())
        let raises: [(MonoBrowserChange, String, String?, String)] = [
            (.turnOn(profile: "p2"), "mono-browser-on", "Read only, Shop", "enabled"), (.enabled(true), "mono-browser-on", "Read only, Ops only", "enabled"),
            (.profile("p2"), "mono-browser-profile", "Shop", "profileId"), (.trust(.act), "mono-browser-act", nil, "trust"),
            (.trust(.fullAuto), "mono-browser-full-auto", nil, "trust"), (.unblock("https://a.example"), "mono-browser-unblock", "https://a.example", "removeBlocked"),
            (.allow("c.example"), "mono-browser-allow", "c.example", "addAllowed"), (.disallow("https://b.example"), "mono-browser-any-site", nil, "removeAllowed"),
        ]
        for (change, action, detail, field) in raises {
            _ = try await backend.change(change, browserOf: "m1")
            let start = body("POST /api/app/actions/start")
            XCTAssertEqual(start["action"] as? String, action)
            XCTAssertEqual(start["monoId"] as? String, "m1")
            XCTAssertNil(start["detail"], "the server is not told the site")
            XCTAssertEqual(fragment(pages.last!)["d"], detail, action)
            let sent = link?.requests("mono.browserUpdate").last?.params ?? [:]
            XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
            XCTAssertNotNil(sent[field], action)
            XCTAssertEqual(sent["confirmFullAuto"] as? Bool, change == .trust(.fullAuto) ? true : nil)
        }
        XCTAssertEqual(link?.requests("mono.browserUpdate").first?.params["profileId"] as? String, "p2", "on and its profile are one change")
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").count, raises.count, "a passkey for each")
    }

    func testAComputerWithSeveralProfilesIsSentTheWholeList() async throws {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup", "monoBrowserProfiles"])
        defer { backend.close() }
        link?.answer("mono.browserSettings", browser(["allowedProfileIds": ["p1", "p2", "gone"]]))
        let read = try await backend.browser(of: "m1")
        XCTAssertEqual(read.allowedProfileIds, ["p1", "p2", "gone"])
        XCTAssertEqual(read.missingProfileIds, ["gone"])

        // Taking a profile off asks for nothing.
        _ = try await backend.change(.removeProfile("gone", newDefault: nil), browserOf: "m1")
        var sent = link?.requests("mono.browserUpdate").last?.params ?? [:]
        XCTAssertEqual(sent["allowedProfileIds"] as? [String], ["p1", "p2"])
        XCTAssertNil(sent["profileId"])
        XCTAssertNil(sent["ticket"])
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)

        // The default passing on is confirmed with the profile that takes its place.
        _ = try await backend.change(.removeProfile("p1", newDefault: "p2"), browserOf: "m1")
        sent = link?.requests("mono.browserUpdate").last?.params ?? [:]
        XCTAssertEqual(sent["allowedProfileIds"] as? [String], ["p2", "gone"])
        XCTAssertEqual(sent["profileId"] as? String, "p2")
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
        XCTAssertEqual(body("POST /api/app/actions/start")["action"] as? String, "mono-browser-profile")
        XCTAssertEqual(fragment(pages.last!)["d"], "Shop")

        link?.answer("mono.browserSettings", browser(["allowedProfileIds": ["p1"]]))
        _ = try await backend.change(.allowProfile("p2"), browserOf: "m1")
        sent = link?.requests("mono.browserUpdate").last?.params ?? [:]
        XCTAssertEqual(sent["allowedProfileIds"] as? [String], ["p1", "p2"])
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
        XCTAssertEqual(fragment(pages.last!)["d"], "Shop")

        // The computer has only this one by now: nothing is sent.
        let count = link?.requests("mono.browserUpdate").count
        await refused("changed") { _ = try await backend.change(.removeProfile("p1", newDefault: "p2"), browserOf: "m1") }
        XCTAssertEqual(link?.requests("mono.browserUpdate").count, count)
    }

    func testAComputerWithOneProfileKeepsTheSingleChoice() async throws {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        // Even a list in the reply is not offered without the capability.
        link?.answer("mono.browserSettings", browser(["allowedProfileIds": ["p1"]]))
        let read = try await backend.browser(of: "m1")
        XCTAssertNil(read.allowedProfileIds)
        await refused("changed") { _ = try await backend.change(.allowProfile("p2"), browserOf: "m1") }
        XCTAssertTrue(link?.requests("mono.browserUpdate").isEmpty ?? false)
        _ = try await backend.change(.profile("p2"), browserOf: "m1")
        let sent = link?.requests("mono.browserUpdate").last?.params ?? [:]
        XCTAssertEqual(sent["profileId"] as? String, "p2")
        XCTAssertNil(sent["allowedProfileIds"])
    }

    func testAChangeOnTheComputerWhileThePageIsOpenEndsTheRaise() async {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        for (change, over) in [(MonoBrowserChange.enabled(true), ["profileId": "p2"]), (.enabled(true), ["trust": "full-auto"]), (.unblock("https://a.example"), ["enabled": false])] as [(MonoBrowserChange, [String: Any])] {
            link?.answer("mono.browserSettings", browser())
            page { state in
                self.link?.answer("mono.browserSettings", self.browser(over))
                return "code=\(self.code)&state=\(state)"
            }
            await refused("changed") { _ = try await backend.change(change, browserOf: "m1") }
        }
        XCTAssertTrue(link?.requests("mono.browserUpdate").isEmpty ?? false)
    }

    // MARK: Another computer, another action

    func testNothingOfOneComputerReachesAnother() async {
        let backend = await connect(capabilities: ["monoReset", "monoDelete", "monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        let first = link, asked = FakeServer.calls("POST /api/app/actions/start").count
        FakeServer.on("GET /api/desktops/B", 200, ["publicKey": Base64URL.encode(key), "fingerprint": keyFingerprint(publicKey: key)])
        FakeServer.on("POST /api/desktops/B/grants", 200, ["grant": ["state": "confirmed"]])
        model.switchTo(Desktop(["id": "B", "name": "Mac B"])!)
        await until("the other link") { self.link !== first }
        link?.listener.onState(stateJson: JSON.text(["capabilities": ["monoReset"]]))
        link?.listener.onStatus(status: .confirmed(permission: "control"))
        await until("the other computer") { self.model.confirmed && self.model.canControl && !self.model.desktopState.isEmpty }
        func dropped(_ body: () async throws -> Void) async {
            do { try await body(); XCTFail("went through") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        }
        await dropped { try await backend.reset(mono: "m1", deleteFiles: false) }
        await dropped { _ = try await self.model.ticket(.monoReset, on: "A", mono: ("m1", "Ops")) }
        await dropped { _ = try await backend.isGone(mono: "m1") }
        await dropped { _ = try await backend.vaultEntries() }
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").count, asked)
        XCTAssertTrue(link?.requests("mono.profile").isEmpty ?? false)
        XCTAssertTrue(link?.requests("mono.reset").isEmpty ?? false)
    }

    func testAComputerThatCannotBeAskedAgainIsNotSaidToBeChanged() async {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        link?.answer("mono.browserSettings", browser())
        page { state in
            self.link?.answer("mono.browserSettings", .failure(LinkError.SessionEnded))
            return "code=\(self.code)&state=\(state)"
        }
        await refused("not_sent") { _ = try await backend.change(.trust(.act), browserOf: "m1") }
        XCTAssertTrue(link?.requests("mono.browserUpdate").isEmpty ?? false)
    }

    func testATicketForAnotherActionIsDropped() async {
        let backend = await connect(capabilities: ["monoReset"])
        defer { backend.close() }
        page { state in
            FakeServer.on("POST /api/app/actions/exchange", 200, ["action": "selection-widen", "ticket": "ticket-1", "expiresAt": 1])
            return "code=\(self.code)&state=\(state)"
        }
        await refused { try await backend.reset(mono: "m1", deleteFiles: false) }
        XCTAssertTrue(link?.requests("mono.reset").isEmpty ?? false)
    }

    func testTakingBrowserAccessAwayAsksForNothing() async throws {
        FakeServer.on("GET /api/auth/app", 200, ["enabled": true, "features": []])
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        link?.answer("mono.browserSettings", browser(["trust": "act"]))
        for change in [MonoBrowserChange.enabled(false), .trust(.readOnly), .block("https://c.example")] { _ = try await backend.change(change, browserOf: "m1") }
        XCTAssertEqual(link?.requests("mono.browserUpdate").count, 3)
        XCTAssertTrue(link?.requests("mono.browserUpdate").allSatisfy { $0.params["ticket"] == nil } ?? false)
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)
        // The server does not take a raise: nothing is asked or sent.
        XCTAssertNotNil(backend.browserElsewhere)
        await refused { _ = try await backend.change(.trust(.fullAuto), browserOf: "m1") }
        XCTAssertEqual(link?.requests("mono.browserUpdate").count, 3)
    }

    func testARaiseThatIsCancelledOrNotTakenChangesNothing() async {
        let backend = await connect(capabilities: ["monoBrowser", "monoBrowserSetup"])
        defer { backend.close() }
        link?.answer("mono.browserSettings", browser(setupAllowed: false))
        await refused { _ = try await backend.change(.trust(.act), browserOf: "m1") }
        XCTAssertTrue(pages.count == 1, "only the sign-in")
        link?.answer("mono.browserSettings", browser())
        page { "error=cancelled&state=\($0)" }
        await refused("cancelled") { _ = try await backend.change(.trust(.act), browserOf: "m1") }
        XCTAssertTrue(link?.requests("mono.browserUpdate").isEmpty ?? false)
        link?.listener.onState(stateJson: JSON.text(["capabilities": ["monoBrowser"]]))
        await until("an older computer") { backend.browserElsewhere != nil }
    }

    // MARK: The vault

    private let entry = VaultEntry(id: "v1", name: "Staging", origin: "https://shop.example", username: "u")
    private let fake = "not-a-real-value"

    private func failed(_ failure: VaultFailure, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("went through", file: file, line: line) } catch {
            XCTAssertEqual((error as? VaultError)?.failure, failure, file: file, line: line)
        }
    }

    func testAVaultChangeNamesTheEntryAndTheSiteButNeverTheValue() async throws {
        let backend = await connect()
        defer { backend.close() }
        pages = []
        let cases: [(value: String, site: String, action: String, detail: String?, sent: [String])] = [
            (fake, entry.origin, "vault-value", nil, ["name", "ticket", "value"]),
            ("", "https://new.example", "vault-site", "https://new.example", ["name", "origin", "ticket"]),
            (fake, "", "vault-value-site", "No site", ["name", "origin", "ticket", "value"]),
        ]
        for wanted in cases {
            var draft = VaultDraft(entry)
            draft.value = VaultSecret(wanted.value)
            draft.origin = wanted.site
            try await backend.updateVaultEntry(entry, to: draft)
            let start = body("POST /api/app/actions/start"), page = try XCTUnwrap(pages.last)
            XCTAssertEqual(start["action"] as? String, wanted.action)
            XCTAssertEqual(start["entryId"] as? String, "v1")
            XCTAssertEqual(fragment(page)["n"], "Staging")
            XCTAssertEqual(fragment(page)["d"], wanted.detail)
            XCTAssertEqual(link?.requests("vault.update").last?.params.keys.sorted(), wanted.sent)
            XCTAssertFalse(page.absoluteString.contains(fake))
        }
        for route in ["POST /api/app/actions/start", "POST /api/app/actions/exchange"] {
            for call in FakeServer.calls(route) { XCTAssertFalse(String(describing: call.body).contains(fake), "the server gets no value") }
        }
        var draft = VaultDraft(entry)
        draft.name = "Renamed"
        try await backend.updateVaultEntry(entry, to: draft)
        XCTAssertEqual(pages.count, cases.count, "a name needs no passkey")
        XCTAssertNil(link?.requests("vault.update").last?.params["ticket"])
    }

    func testAValueIsShownOnlyAfterItsOwnPasskey() async throws {
        let backend = await connect()
        defer { backend.close() }
        pages = []
        link?.answer("vault.reveal", .success(JSON.text(["value": fake])))
        for count in 1...2 {
            let value = try await backend.revealVaultEntry(entry)
            XCTAssertEqual(value.reveal(), fake)
            XCTAssertEqual(pages.count, count, "a new passkey each time")
        }
        XCTAssertEqual(body("POST /api/app/actions/start")["action"] as? String, "vault-reveal")
        let sent = link?.requests("vault.reveal").last?.params ?? [:]
        XCTAssertEqual(sent["name"] as? String, "v1")
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
        link?.answer("vault.reveal", .failure(LinkError.SessionEnded))
        await failed(.offline) { _ = try await backend.revealVaultEntry(entry) }
    }

    func testLeavingTheAppWhileThePageIsOpenDropsTheValue() async {
        let backend = await connect()
        defer { backend.close() }
        let store = backend.store
        page { state in
            store.vault.enteredBackground()
            return "code=\(self.code)&state=\(state)"
        }
        var draft = VaultDraft(entry)
        draft.value = VaultSecret(fake)
        await failed(.cleared) { try await backend.updateVaultEntry(entry, to: draft) }
        do { _ = try await backend.revealVaultEntry(entry); XCTFail("asked") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(link?.requests("vault.update").isEmpty ?? false)
        XCTAssertTrue(link?.requests("vault.reveal").isEmpty ?? false)
        // Another page took the form away, as a notification can.
        page { state in
            store.path = []
            return "code=\(self.code)&state=\(state)"
        }
        store.path = [.vault(.list)]
        store.openVaultForm(entry)
        store.vault.draft.value = VaultSecret(fake)
        await store.saveVaultForm(editing: entry)
        XCTAssertNil(store.vault.problem, "not on the next entry")
        XCTAssertEqual(store.toast, "Staging was not saved")
        XCTAssertTrue(link?.requests("vault.update").isEmpty ?? false)
        // A site is no secret, so it is still saved.
        draft = VaultDraft(entry)
        draft.origin = "https://new.example"
        try? await backend.updateVaultEntry(entry, to: draft)
        XCTAssertEqual(link?.requests("vault.update").count, 1)
    }

    func testTheVaultAsksTheComputerForNothingWithoutATicket() async {
        FakeServer.on("GET /api/auth/app", 200, ["enabled": true, "features": ["vault"]])
        let backend = await connect()
        defer { backend.close() }
        XCTAssertTrue(backend.canChangeVault)
        XCTAssertFalse(backend.canRevealVault, "a name of its own in the server's list")
        await failed(.notConfirmed) { _ = try await backend.revealVaultEntry(entry) }
        var draft = VaultDraft(entry)
        draft.value = VaultSecret(fake)
        func all(_ failure: VaultFailure) async {
            await failed(failure) { try await backend.updateVaultEntry(entry, to: draft) }
            await failed(failure) { try await backend.removeVaultEntry(entry) }
        }
        page { "error=cancelled&state=\($0)" }
        await all(.passkeyCancelled)
        page { _ in "code=\(self.code)&state=\(self.code)" }
        await all(.notConfirmed)
        FakeServer.on("POST /api/app/actions/start", 429, ["error": "x", "code": "rate_limited"])
        await all(.rateLimited)
        for method in ["vault.update", "vault.remove", "vault.reveal"] { XCTAssertTrue(link?.requests(method).isEmpty ?? false, method) }
    }

    func testALostDeleteIsLookedUpAndNeverSentAgain() async throws {
        let backend = await connect()
        defer { backend.close() }
        let store = backend.store
        let listed = Result<String, Error>.success(JSON.text(["entries": [["id": "v1", "name": "Staging", "origin": "https://shop.example", "username": "u"]]]))
        link?.answer("vault.remove", .failure(LinkError.SessionEnded))
        link?.answer("vault.list", .success(#"{"entries":[]}"#))
        try await backend.removeVaultEntry(entry)
        link?.answer("vault.list", listed)
        await failed(.maybeDeleted) { try await backend.removeVaultEntry(entry) }
        // An error proves nothing either: the list is read, and only then is it said to be there.
        link?.answer("vault.remove", .failure(LinkError.Desktop(message: "Something else", code: nil, retryAfter: nil)))
        await failed(.notDeleted) { try await backend.removeVaultEntry(entry) }
        link?.answer("vault.list", .success(#"{"entries":[]}"#))
        try await backend.removeVaultEntry(entry)
        link?.answer("vault.remove", .failure(LinkError.SessionEnded))
        link?.answer("vault.list", .failure(LinkError.SessionEnded))
        await failed(.maybeDeleted) { try await backend.removeVaultEntry(entry) }
        XCTAssertEqual(link?.requests("vault.remove").count, 5)

        // On the page: a cancelled passkey leaves the entry, and a refusal asks again with the reason.
        store.vault.list = .loaded([entry])
        store.path = [.vault(.list), .vault(.entry(id: "v1"))]
        store.vault.sheet = .delete(id: "v1")
        page { "error=cancelled&state=\($0)" }
        await store.deleteVaultEntry(entry)
        XCTAssertNil(store.vault.sheet)
        XCTAssertEqual(store.vault.problem, .passkeyCancelled)
        page { "code=\(self.code)&state=\($0)" }
        link?.answer("vault.remove", .failure(LinkError.Desktop(message: "no", code: "fresh_required", retryAfter: nil)))
        await store.deleteVaultEntry(entry)
        XCTAssertEqual(store.vault.sheet, .delete(id: "v1"))
        XCTAssertEqual(store.vault.problem, .notConfirmed)
        link?.answer("vault.remove", .success("{}"))
        await store.deleteVaultEntry(entry)
        XCTAssertNil(store.vault.sheet)
        XCTAssertEqual(store.path, [.vault(.list)])
        XCTAssertEqual(store.toast, "Staging deleted")
    }

    // MARK: A new device

    private let waiting = DeviceAccess(id: "device-2", name: "New laptop", fingerprint: "cdcd cdcd cdcd", access: .waiting)

    private func grants(_ state: String?) {
        FakeServer.on("GET /api/desktops/A/grants", 200, ["grants": state.map { [["deviceId": "device-2", "deviceName": "New laptop", "state": $0, "permission": "read", "fingerprint": "cdcdcdcdcdcd"]] } ?? []])
    }

    func testConfirmingADeviceSendsATicketForThatDevice() async throws {
        // As in the web app, a phone that is read only may do this.
        let backend = await connect("read", capabilities: ["deviceApproval"])
        defer { backend.close() }
        XCTAssertTrue(backend.canConfirmDevices)
        XCTAssertFalse(backend.canUsePasskeyForDevices, "revoking stays in the web app and on the computer")
        grants("confirmed")
        try await backend.confirm(device: waiting)
        let start = body("POST /api/app/actions/start")
        XCTAssertEqual(start["action"] as? String, "device-confirm")
        XCTAssertEqual(start["targetDeviceId"] as? String, "device-2")
        XCTAssertEqual(start["deviceId"] as? String, "device-1")
        XCTAssertNil(start["monoId"])
        XCTAssertNil(fragment(pages.last!)["n"], "the page has the name from the server")
        let sent = link?.requests("device.confirm").last?.params ?? [:]
        XCTAssertEqual(sent["deviceId"] as? String, "device-2")
        XCTAssertEqual(sent["ticket"] as? String, "ticket-1")
    }

    func testADeviceIsNotConfirmedWithoutThePageOrTheComputersWord() async {
        let backend = await connect(capabilities: ["other"])
        defer { backend.close() }
        XCTAssertFalse(backend.canConfirmDevices)
        await refused { try await backend.confirm(device: waiting) }
        link?.listener.onState(stateJson: JSON.text(["capabilities": ["deviceApproval"]]))
        await until("a computer that takes it") { backend.canConfirmDevices }
        page { "error=cancelled&state=\($0)" }
        await refused("cancelled") { try await backend.confirm(device: waiting) }
        model.handoffFeatures = []
        await refused { try await backend.confirm(device: waiting) }
        XCTAssertEqual(FakeServer.calls("POST /api/app/actions/start").count, 1)
        XCTAssertTrue(link?.requests("device.confirm").isEmpty ?? false)
    }

    func testAfterALostAnswerTheListSaysWhetherTheDeviceIsIn() async throws {
        let backend = await connect(capabilities: ["deviceApproval"])
        defer { backend.close() }
        link?.answer("device.confirm", .failure(LinkError.SessionEnded))
        await refused("timeout") { try await backend.confirm(device: waiting) }
        grants("confirmed")
        let there = try await backend.wasConfirmed(device: waiting)
        XCTAssertTrue(there)
        grants(nil)
        let gone = try await backend.wasConfirmed(device: waiting)
        XCTAssertFalse(gone)
        XCTAssertEqual(link?.requests("device.confirm").count, 1, "never sent again by itself")
    }

    // MARK: New Mono

    private let chosen = MonoSetup(model: "claude:opus", harness: "claude", settings: ["effort": "high"], account: "work", access: "supervised")

    private func makeMono(_ backend: LinkBackend, _ setup: MonoSetup) async throws -> MadeMono {
        try await backend.createMono(name: "Scout", look: MonoLook(.dino, MonoLook.violet), projects: [], setup: setup)
    }

    /// The calls about the new Mono, in order; the list the app reads for itself is left out.
    private var monoCalls: [String] {
        (link?.methods ?? []).filter { ["mono.create", "mono.update", "models.list", "session.configure"].contains($0) }
    }

    private func refusal(_ message: String) -> Result<String, Error> { .failure(LinkError.Desktop(message: message, code: nil, retryAfter: nil)) }

    func testAnUntouchedNewMonoSendsNoSetting() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("mono.create", .success(#"{"monoId":"m9"}"#))
        let made = try await makeMono(backend, MonoSetup())
        XCTAssertNil(made.unsaved)
        XCTAssertEqual(made.chat.id, "m9")
        XCTAssertEqual(monoCalls, ["mono.create", "mono.update"])
    }

    func testANewMonosSettingsAreSentOnceItsChatIsOpen() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("mono.create", .success(#"{"monoId":"m9"}"#))
        link?.script("models.list", [refusal("This conversation is still opening on desktop; try again")])
        let made = try await makeMono(backend, chosen)
        XCTAssertNil(made.unsaved)
        XCTAssertEqual(monoCalls, ["mono.create", "mono.update", "models.list", "models.list", "session.configure", "session.configure", "session.configure"])
        let sent = link?.requests("session.configure").map(\.params) ?? []
        XCTAssertEqual(sent.map { $0["conversationId"] as? String }, ["mono:m9", "mono:m9", "mono:m9"])
        XCTAssertEqual(sent.first?["model"] as? String, "claude:opus")
        XCTAssertEqual(sent.first?["harness"] as? String, "claude")
        XCTAssertEqual(sent.first?["modelSettings"] as? [String: String], ["effort": "high"])
        XCTAssertEqual(sent.dropFirst().first?["providerAccountId"] as? String, "work")
        XCTAssertEqual(sent.dropFirst().first?["switchAccount"] as? Bool, true)
        XCTAssertEqual(sent.last?["runtimeMode"] as? String, "supervised")
    }

    func testAPartThatWasNotSavedIsNamedAndNoSecondMonoIsMade() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("mono.create", .success(#"{"monoId":"m9"}"#))
        link?.script("session.configure", [refusal("Unknown model")])
        let made = try await makeMono(backend, chosen)
        XCTAssertEqual(made.unsaved, "Scout was created, but the model and the account were not saved: Unknown model Set it in Edit Mono.")
        // The account is not sent without its model; the access still is.
        XCTAssertEqual(link?.requests("session.configure").count, 2)
        XCTAssertEqual(link?.requests("session.configure").last?.params["runtimeMode"] as? String, "supervised")
        XCTAssertEqual(link?.requests("mono.create").count, 1)
    }

    func testFullAccessOfANewMonoAsksForThePasskeyAfterItIsMade() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("mono.create", .success(#"{"monoId":"m9"}"#))
        let made = try await makeMono(backend, MonoSetup(access: "full-access"))
        XCTAssertNil(made.unsaved)
        XCTAssertTrue(link?.requests("session.configure").isEmpty ?? false, "not before the passkey")
        XCTAssertTrue(FakeServer.calls("POST /api/app/actions/start").isEmpty)
        try await backend.turnOnFullAccess(mono: made.chat.id)
        XCTAssertEqual(body("POST /api/app/actions/start")["monoId"] as? String, "m9")
        XCTAssertEqual(monoCalls, ["mono.create", "mono.update", "models.list", "session.configure"])
        XCTAssertEqual(link?.requests("session.configure").last?.params["ticket"] as? String, "ticket-1")
    }

    func testACancelledPasskeyLeavesTheNewMonoWithoutFullAccess() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("mono.create", .success(#"{"monoId":"m9"}"#))
        let made = try await makeMono(backend, MonoSetup(access: "full-access"))
        page { "error=cancelled&state=\($0)" }
        do { try await backend.turnOnFullAccess(mono: made.chat.id); XCTFail("turned on") } catch {}
        XCTAssertTrue(link?.requests("session.configure").isEmpty ?? false)
        XCTAssertEqual(link?.requests("mono.create").count, 1)
    }

    func testNewMonoOptionsChooseNothingAndGiveAuto() async throws {
        let backend = await connect()
        defer { backend.close() }
        link?.answer("models.list", .success(JSON.text([
            "models": [["id": "claude:opus", "harness": "claude", "name": "Opus"]],
            "accounts": [["id": "default", "provider": "claude", "label": "Default"], ["id": "work", "provider": "claude", "label": "Work"]],
            "selectedAccounts": ["claude": "work"], "runtimeModes": [["id": "auto"], ["id": "supervised"]],
            "current": ["harness": "codex", "model": "codex:x", "runtimeMode": "supervised"],
        ])))
        let options = try await backend.newMonoOptions()
        XCTAssertEqual(options.catalog.access, "auto")
        XCTAssertNil(options.catalog.current)
        XCTAssertEqual(options.accounts["claude"], "work")
        XCTAssertNil(link?.requests("models.list").last?.params["conversationId"])
        var draft = NewMonoDraft(options)
        XCTAssertEqual(draft.setup, MonoSetup())
        draft.apply(.model(id: "claude:opus", harness: "claude"))
        XCTAssertEqual(draft.catalog.account, "work")
        XCTAssertNil(draft.setup.account, "shown, not sent: it is the computer's own choice")
        draft.apply(.account("default"))
        draft.apply(.access("full-access"))
        XCTAssertEqual(draft.setup, MonoSetup(model: "claude:opus", harness: "claude", account: "default", access: "full-access"))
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
        let site = WebHandoff.page(server: server, request: request, state: code, name: "Ops", detail: "https://a.example/?x=1&s=y")!
        XCTAssertEqual(fragment(site)["d"], "https://a.example/?x=1&s=y")
        XCTAssertEqual(fragment(site)["s"], code)
    }
}
