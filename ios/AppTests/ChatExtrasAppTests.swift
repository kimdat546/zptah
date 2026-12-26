import SwiftUI
import XCTest
@testable import Zptah
@testable import ZptahUI

/// Files of a chat, asking for Control, and what is kept on disk, on the real app's code path.
@MainActor
final class ChatExtrasAppTests: XCTestCase {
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
        for id in ["A", "B"] {
            FakeServer.on("GET /api/desktops/\(id)", 200, ["publicKey": Base64URL.encode(key), "fingerprint": keyFingerprint(publicKey: key)])
            FakeServer.on("POST /api/desktops/\(id)/grants", 200, ["grant": ["state": "confirmed"]])
        }
        FakeServer.on("POST /api/auth/logout")
        links = []
        WritingDisk.app?.wipe()
        makeModel()
    }

    override func tearDown() async throws {
        WritingDisk.app?.wipe()
        model.disconnect()
        model = nil
        WorkerAPI.testProtocols = []
    }

    private func makeModel() {
        model = AppModel()
        model.makeLink = { [unowned self] config, listener in
            let link = FakeLink(config, listener)
            self.links.append(link)
            return link
        }
    }

    @discardableResult
    private func connect(_ id: String = "A", permission: String = "control", capabilities: [String] = ["mentionedFiles", "mentionedFiles2"]) async -> FakeLink {
        let before = links.count
        model.switchTo(Desktop(["id": id, "name": "Mac \(id)"])!)
        await until("a link to \(id)") { links.count > before }
        let link = links.last!
        link.listener.onStatus(status: .confirmed(permission: permission))
        await until("confirmed") { model.confirmed }
        link.listener.onState(stateJson: JSON.text(["capabilities": capabilities]))
        await until("capabilities") { model.desktopState["capabilities"] != nil }
        return link
    }

    private func refused(_ code: String) -> Result<String, Error> { .failure(LinkError.Desktop(message: "no", code: code, retryAfter: nil)) }
    private let session = ChatRef(.session, id: "s1", title: "One")

    // MARK: Computers

    func testAListOfComputersThatCannotBeReadSaysWhy() async {
        await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        FakeServer.on("GET /api/desktops", 503, ["error": "down"])
        await backend.loadComputers()
        XCTAssertNotNil(backend.store.computersProblem)
        XCTAssertFalse(backend.store.computersRead)
        FakeServer.on("GET /api/desktops", 200, ["desktops": [["id": "A", "name": "Mac A"]]])
        FakeServer.on("GET /api/desktops/A/peers", 200, ["peers": []])
        await backend.loadComputers()
        XCTAssertNil(backend.store.computersProblem)
        XCTAssertTrue(backend.store.computersRead)
        XCTAssertEqual(backend.store.computers.map(\.name), ["Mac A"])
        FakeServer.on("GET /api/desktops", 503, ["error": "down"])
        await backend.loadComputers()
        XCTAssertNotNil(backend.store.computersProblem, "the old list stays and says so")
        XCTAssertEqual(backend.store.computers.count, 1)
    }

    func testComputerSettingsNamesWhatItCouldNotRead() async {
        let link = await connect(capabilities: ["hostHealth"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        FakeServer.on("GET /api/desktops/A/grants", 503, ["error": "down"])
        FakeServer.on("GET /api/desktops/A/peers", 200, ["peers": []])
        link.answer("desktop.updateStatus", .success(#"{"current":"1.0.0","latest":"1.0.0","updateAvailable":false}"#))
        link.answer("device.selection", refused("unknown_method"))
        link.answer("host.health", .failure(LinkError.SessionEnded))
        let summary = await backend.computerSummary()
        XCTAssertEqual(summary.unread, [.devices, .health], "not what the computer is too old to know")
        XCTAssertNil(summary.updateVersion)
        XCTAssertEqual(summary.linkedComputers, 0)
        link.listener.onStatus(status: .connecting)
        await until("the link is away") { !model.confirmed }
        let offline = await backend.computerSummary()
        XCTAssertTrue(offline.unread.isSuperset(of: [.health, .update, .projects]))
    }

    // MARK: What iOS blocks

    func testBlockedNotificationsAndLocationAreShownAsBlocked() async {
        model.notificationAccess = { .denied }
        model.stayBlocked = { true }
        await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        await until("the settings say it") { backend.store.settings.notificationsBlocked && backend.store.settings.stayBlocked }
        XCTAssertNotEqual(backend.store.nextSteps, [.notificationsBlocked], "somebody who said no earlier is left alone")
        model.notificationAccess = { .authorized }
        model.stayBlocked = { false }
        model.foreground()
        await until("allowed since") { !backend.store.settings.notificationsBlocked && !backend.store.settings.stayBlocked }
    }

    // MARK: Files

    private func failure(of read: () async throws -> FileContent) async -> FileFailure? {
        do { _ = try await read(); return nil } catch { return error as? FileFailure }
    }

    func testAMarkdownFileOfAChatIsReadInParts() async throws {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.script("chat.mentionedFile", [
            .success(##"{"kind":"markdown","encoding":"utf8","data":"# On","size":8,"nextOffset":4}"##),
            .success(#"{"kind":"markdown","encoding":"utf8","data":"e\n","size":8}"#),
        ])
        let file = try await backend.file(FileRef(chat: session, path: "docs/a.md"), asset: nil)
        XCTAssertEqual(file.kind, .markdown)
        XCTAssertEqual(String(decoding: file.data, as: UTF8.self), "# One\n")
        XCTAssertEqual(link.requests("chat.mentionedFile").map { $0.params["path"] as? String }, ["docs/a.md", "docs/a.md"])
    }

    func testWhyAFileOfAChatDoesNotOpen() async {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let ref = FileRef(chat: session, path: "docs/a.md")
        for (answer, expected) in [
            (refused("not_found"), FileFailure.missing), (refused("path_denied"), .hidden), (refused("forbidden"), .outside), (refused("busy"), .busy),
            (.success(#"{"kind":"text","encoding":"utf8","data":"","size":9000000}"#), .tooLarge(megabytes: 8)),
            (.success(#"{"kind":"binary","encoding":"none","size":10}"#), .binary), (.failure(LinkError.SessionEnded), .offline),
        ] {
            link.answer("chat.mentionedFile", answer)
            let said = await failure { try await backend.file(ref, asset: nil) }
            XCTAssertEqual(said, expected)
        }
    }

    func testAnOlderComputerIsNotAskedForAFile() async {
        let link = await connect(capabilities: ["approvals"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let said = await failure { try await backend.file(FileRef(chat: session, path: "a.md"), asset: nil) }
        XCTAssertEqual(said, .notOffered)
        XCTAssertTrue(link.requests("chat.mentionedFile").isEmpty)
    }

    // MARK: Control

    private func grant(permission: String, requested: String?) {
        FakeServer.on("GET /api/desktops/A/grants", 200, ["grants": [
            ["deviceId": "device-1", "state": "confirmed", "permission": permission, "requestedPermission": requested ?? NSNull()] as [String: Any],
        ]])
    }

    private func asked() -> [String?] { FakeServer.calls("PUT /api/desktops/A/grants/device-1").map { $0.body["requestedPermission"] as? String } }

    func testControlIsAskedForAndOnlyTheComputerGivesIt() async throws {
        FakeServer.on("PUT /api/desktops/A/grants/device-1")
        grant(permission: "read", requested: nil)
        let link = await connect(permission: "read")
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        XCTAssertTrue(store.canAskForControl)
        store.requestControl()
        await until("asked") { store.controlAsk == .waiting }
        XCTAssertEqual(asked(), ["control"])
        XCTAssertFalse(store.computer.canControl, "asking gives nothing")
        // The server has it before the computer says so: still nothing.
        grant(permission: "control", requested: nil)
        await store.readControlAsk()
        XCTAssertEqual(store.controlAsk, .waiting)
        XCTAssertFalse(store.computer.canControl)
        XCTAssertFalse(store.canAnswerNow)
        link.listener.onStatus(status: .confirmed(permission: "control"))
        await until("given") { store.computer.canControl }
        XCTAssertEqual(store.controlAsk, .none)
        XCTAssertFalse(store.showsControlRequest)
        XCTAssertEqual(store.toast, "This phone has Control now")
    }

    func testARequestThatIsGoneWasNotGranted() async throws {
        FakeServer.on("PUT /api/desktops/A/grants/device-1")
        grant(permission: "read", requested: "control")
        await connect(permission: "read")
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let store = backend.store
        await store.readControlAsk()
        XCTAssertEqual(store.controlAsk, .waiting, "one made before is found")
        grant(permission: "read", requested: nil)
        await store.readControlAsk()
        XCTAssertEqual(store.controlAsk, .refused)
        XCTAssertFalse(store.computer.canControl)
        // A computer shows a request again only when it is another one.
        store.askForControl()
        await until("asked again") { store.controlAsk == .waiting }
        XCTAssertEqual(asked(), ["read", "control"])
        store.keepReadOnly()
        await until("taken back") { store.controlAsk == .none }
        XCTAssertEqual(asked(), ["read", "control", "read"])
    }

    func testARequestTheServerRefusesIsSaid() async throws {
        FakeServer.on("PUT /api/desktops/A/grants/device-1", 409, ["error": ["code": "conflict", "message": "This device was revoked"]])
        await connect(permission: "read")
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        backend.store.requestControl()
        await until("refused") { backend.store.changes.problem != nil }
        XCTAssertEqual(backend.store.changes.problem?.title, "Control was not requested")
        XCTAssertEqual(backend.store.controlAsk, .none)
        XCTAssertFalse(backend.store.showsControlRequest)
    }

    // MARK: Kept on disk

    private func leave(_ words: String, on id: String, at place: ChatRef? = nil) async {
        await connect(id)
        let backend = LinkBackend(model: model)
        backend.store.page(of: session).draft = words
        if let place { backend.store.open(place) }
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        backend.close()
    }

    /// The app was ended and starts again.
    private func restart() {
        model.disconnect()
        makeModel()
    }

    private func list(_ ids: [String]) {
        FakeServer.on("GET /api/desktops", 200, ["desktops": ids.map { ["id": $0, "name": "Mac \($0)", "online": true] as [String: Any] }])
    }

    func testTheAppGoesBackToItsChatAndDraftAfterItWasEnded() async throws {
        await leave("Half a sent", on: "A", at: session)
        restart()
        model.signedIn = true
        model.prefs.owner = "u1"
        list(["A"])
        await model.loadDesktops()
        await until("the last computer") { model.currentDesktop?.id == "A" && !links.isEmpty }
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        XCTAssertEqual(backend.store.path, [], "not before the computer's list is here")
        backend.store.loaded = true
        model.objectWillChange.send()
        await until("the chat") { !backend.store.path.isEmpty }
        XCTAssertEqual(backend.store.path, [.chat(session)])
        XCTAssertEqual(backend.store.page(of: session).draft, "Half a sent")
    }

    func testANotificationGoesBeforeTheLastPlace() async throws {
        await leave("", on: "A", at: session)
        restart()
        model.signedIn = true
        model.prefs.owner = "u1"
        list(["A"])
        await model.loadDesktops()
        await until("the last computer") { model.currentDesktop?.id == "A" }
        model.pendingOpen = .settings
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        await until("the settings") { !backend.store.path.isEmpty }
        backend.store.loaded = true
        model.objectWillChange.send()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(backend.store.path, [.preferences(.notifications)])
    }

    func testSigningOutDeletesTheUnsentWords() async throws {
        await leave("Words", on: "A", at: session)
        XCTAssertEqual(WritingShelf(disk: WritingDisk.app!, computer: "A").writing(session).draft, "Words")
        model.signedIn = true
        await model.signOut()
        XCTAssertEqual(WritingShelf(disk: WritingDisk.app!, computer: "A").writing(session).draft, "")
        XCTAssertNil(WritingShelf(disk: WritingDisk.app!, computer: "A").lastPlace)
    }

    func testAForgottenComputerLeavesNoWords() async throws {
        await leave("One", on: "A")
        await leave("Two", on: "B")
        model.forgetLocal("A")
        XCTAssertEqual(WritingShelf(disk: WritingDisk.app!, computer: "A").writing(session).draft, "")
        XCTAssertEqual(WritingShelf(disk: WritingDisk.app!, computer: "B").writing(session).draft, "Two")
        // Removed from the account in another place.
        await connect("A")
        model.signedIn = true
        model.prefs.owner = "u1"
        list(["A"])
        await model.loadDesktops()
        XCTAssertEqual(WritingShelf(disk: WritingDisk.app!, computer: "B").writing(session).draft, "")
    }

    func testSentPicturesGoWithTheComputerAndTheAccount() async throws {
        await connect("A")
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
        for (computer, name) in [("A", "a"), ("B", "b")] {
            SentFilesOfComputer(.app, computer: computer).remember("Look", [ComposerAttachment(name: name, mimeType: "image/png", data: picture)], in: session)
        }
        XCTAssertEqual(SentFiles.app.sends.map(\.computer), ["A", "B"])
        model.forgetLocal("A")
        XCTAssertEqual(SentFiles.app.sends.map(\.computer), ["B"])
        let folder = try XCTUnwrap(SentFiles.app.folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        model.signedIn = true
        await model.signOut()
        XCTAssertTrue(SentFiles.app.sends.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: Pictures of a message

    private func jpeg() -> Data { UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).jpegData(withCompressionQuality: 0.8) { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) } }
    private func picture(_ name: String, _ data: Data) -> Result<String, Error> {
        .success(JSON.text(["name": name, "mime": "image/jpeg", "encoding": "base64", "width": 40, "height": 20, "data": data.base64EncodedString()]))
    }

    func testThePictureOfAMessageIsAskedForByItsPlace() async throws {
        let link = await connect(capabilities: ["messageAttachments"])
        let backend = LinkBackend(model: model), data = jpeg()
        defer { backend.close() }
        XCTAssertTrue(backend.store.sendsPictures)
        link.answer("conversation.attachment", picture("shot.png", data))
        let mono = ChatRef(.mono, id: "m1", title: "Pixel")
        let ask = PictureAsk(chat: mono, turnId: "p42t7", itemId: "r7", index: 1, name: "shot.png", at: nil)
        let read = try await backend.picture(ask, maxSide: 400)
        XCTAssertEqual(read, data)
        let sent = try XCTUnwrap(link.requests("conversation.attachment").first)
        XCTAssertEqual(sent.params as NSDictionary, ["conversationId": "mono:m1", "turnId": "p42t7", "itemId": "r7", "index": 1, "maxSide": 400])
        XCTAssertNil(sent.commandId, "a read")

        func failure() async -> PictureFailure? { do { _ = try await backend.picture(ask, maxSide: 400); return nil } catch { return error as? PictureFailure } }
        link.answer("conversation.attachment", picture("other.png", data))
        var failed = await failure()
        XCTAssertEqual(failed, .moved)
        for (code, expected) in [("not_found", PictureFailure.notFound), ("unsupported_target", .unreadable), ("too_large", .tooLarge), ("not_selected", .notSelected), ("revoked", .revoked), ("busy", .busy)] {
            link.answer("conversation.attachment", refused(code))
            failed = await failure()
            XCTAssertEqual(failed, expected)
        }
        link.answer("conversation.attachment", .failure(LinkError.Desktop(message: "Invalid mobile parameters", code: nil, retryAfter: nil)))
        failed = await failure()
        XCTAssertEqual(failed, .other("Invalid mobile parameters"))
        link.answer("conversation.attachment", .failure(LinkError.SessionEnded))
        failed = await failure()
        XCTAssertEqual(failed, .offline)
        // The place is one of this computer.
        let other = await connect("B", capabilities: ["messageAttachments"])
        failed = await failure()
        XCTAssertEqual(failed, .offline)
        XCTAssertTrue(other.requests("conversation.attachment").isEmpty)
    }

    func testAnOlderComputerIsNotAskedForPictures() async {
        let link = await connect(capabilities: ["mentionedFiles"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        XCTAssertFalse(backend.store.sendsPictures)
        link.listener.onState(stateJson: JSON.text(["capabilities": ["messageAttachments"]]))
        await until("updated") { backend.store.sendsPictures }
        link.listener.onStatus(status: .connecting)
        await until("away") { !model.confirmed }
        XCTAssertTrue(backend.store.sendsPictures, "the names stay while the connection is away")
    }

    func testPicturesTheComputerSentGoWithItAndTheAccount() async throws {
        let folder = try XCTUnwrap(SentFiles.app.folder)
        let names = { (FileManager.default.subpaths(atPath: folder.path) ?? []).filter { $0.hasSuffix(".jpg") } }
        SentFiles.app.wipe()
        await connect("A")
        for computer in ["A", "B"] { SentFiles.app.keepReceived(jpeg(), "one", 400, computer: computer, turn: SentFiles.app.forgotten) }
        await SentFiles.app.settle()
        XCTAssertEqual(names().count, 2)
        model.forgetLocal("A")
        XCTAssertEqual(names().count, 1)
        model.signedIn = true
        await model.signOut()
        XCTAssertEqual(names().count, 0)
    }

    // MARK: Cloud

    func testWhetherThereIsACloudIsOnlyWhatTheComputerSays() async throws {
        let link = await connect(capabilities: ["cloud"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        XCTAssertEqual(backend.store.cloudOffer, .offered)
        link.listener.onState(stateJson: JSON.text(["capabilities": ["approvals"]]))
        await until("not offered") { backend.store.cloudOffer == .notOffered }
        // Another computer that has not said anything.
        model.switchTo(Desktop(["id": "B", "name": "Mac B"])!)
        let other = LinkBackend(model: model)
        defer { other.close() }
        XCTAssertEqual(other.store.cloudOffer, .unknown)
        XCTAssertNotNil(other.store.cloudGap)
    }

    func testTheOneProjectOfAMonoIsFound() async throws {
        let link = await connect()
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let mono = ChatRef(.mono, id: "m1", title: "Pixel")
        let page = { backend.store.projectPage(of: mono, .changes, title: "Changes") }
        func session(_ id: String, _ project: String) -> [String: Any] { ["id": id, "projectId": project, "title": id, "branch": "main", "updatedAt": 1, "monoId": "m1"] }
        func answer(_ sessions: [[String: Any]]) async {
            link.answer("workspace.list", .success(JSON.text(["projects": [["id": "p1", "name": "shop"], ["id": "p2", "name": "site"]], "monos": [["id": "m1", "name": "Pixel"]], "sessions": sessions])))
            await backend.refresh()
        }
        await answer([session("s1", "p1"), session("s2", "p1")])
        guard case .files(.project(let ref, tab: .changes)) = page() else { return XCTFail("\(page())") }
        XCTAssertEqual(ref.projectId, "p1")
        await answer([session("s1", "p1"), session("s2", "p2")])
        guard case .unavailable = page() else { return XCTFail("\(page())") }
    }
}
