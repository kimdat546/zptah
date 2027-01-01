import CryptoKit
import XCTest
@testable import Zptah
@testable import ZptahUI

/// A video of a chat over a link and a server the test controls: `file.prepare`, the download and what opens.
@MainActor
final class MediaAppTests: XCTestCase {
    private var model: AppModel!
    private var links: [FakeLink] = []
    private let server = "https://zptah.test"
    private let key = Data(repeating: 7, count: 32)
    private let object = String(repeating: "a", count: 64) + "." + String(repeating: "b", count: 16)
    private let plain = Data((0..<5000).map { UInt8($0 % 251) })
    private var route: String { "GET /api/transfers/A/\(object)" }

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

    /// The object as the desktop seals it, and what `file.prepare` answers for it.
    private func prepared() throws -> (sealed: Data, reply: String) {
        let secret = Data(repeating: 3, count: 32).base64EncodedString(), prefix = Data(repeating: 4, count: 8).base64EncodedString()
        let cipher = try TransferCipher(key: secret, nonce: prefix, chunkBytes: 1024)
        var sealed = Data()
        for index in 0..<cipher.chunks(plain.count) {
            let piece = Data(plain.dropFirst(index * 1024).prefix(1024))
            sealed += try cipher.seal(piece, index: index, last: index == cipher.chunks(plain.count) - 1)
        }
        let hash = SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined()
        return (sealed, JSON.text([
            "name": "demo.mp4", "path": "/Volumes/My Drive/demo.mp4", "kind": "binary", "mime": "application/octet-stream", "size": plain.count,
            "hash": hash, "object": object, "key": secret, "nonce": prefix, "chunkBytes": 1024, "reused": false,
        ]))
    }

    private let ref = FileRef(chat: ChatRef(.session, id: "s1", title: "One"), path: "/Volumes/My Drive/demo.mp4")

    private func failure(_ backend: LinkBackend) async -> MediaFailure? {
        do {
            let file = try await backend.media(ref) { _ in }
            MediaFolder.remove(file.url)
            return nil
        } catch {
            return error as? MediaFailure
        }
    }

    func testTheFileIsPreparedDownloadedWithTheSessionAndOpened() async throws {
        let link = await connect(["fileTransfer"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let object = try prepared()
        link.answer("file.prepare", .success(object.reply))
        FakeServer.on(route, 200, data: object.sealed)
        var steps: [MediaProgress] = []
        let file = try await backend.media(ref) { steps.append($0) }
        defer { MediaFolder.remove(file.url) }
        XCTAssertEqual(try Data(contentsOf: file.url), plain)
        XCTAssertEqual(file.url.lastPathComponent, "demo.mp4")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.url.deletingLastPathComponent().path), ["demo.mp4"], "the ciphertext stays")
        XCTAssertEqual(link.requests("file.prepare").first?.params["path"] as? String, ref.path)
        XCTAssertEqual(link.requests("file.prepare").first?.params["conversationId"] as? String, "s1")
        XCTAssertEqual(FakeServer.calls(route).first?.cookie, "\(WorkerAPI.cookieName)=cookie-1")
        XCTAssertEqual(steps.first, .preparing)
        XCTAssertTrue(steps.contains(.downloading(received: 0, total: plain.count)))
        XCTAssertTrue(steps.contains(.opening))
    }

    func testAnObjectThatIsGoneIsPreparedOnceMore() async throws {
        let link = await connect(["fileTransfer"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("file.prepare", .success(try prepared().reply))
        FakeServer.on(route, 404, data: Data())
        let failed = await failure(backend)
        XCTAssertEqual(failed, .network)
        XCTAssertEqual(link.requests("file.prepare").count, 2)
    }

    func testRefusalsAndBadCopies() async throws {
        let link = await connect(["fileTransfer"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        link.answer("file.prepare", .failure(LinkError.Desktop(message: "Not allowed from a remote device", code: "forbidden", retryAfter: nil)))
        var got = await failure(backend)
        XCTAssertEqual(got, .outside)
        let object = try prepared()
        link.answer("file.prepare", .success(object.reply))
        FakeServer.on(route, 401, data: Data())
        got = await failure(backend)
        XCTAssertEqual(got, .signedOut)
        FakeServer.on(route, 200, data: Data(object.sealed.dropLast()))
        got = await failure(backend)
        XCTAssertEqual(got, .damaged)
        FakeServer.on(route, 200, data: object.sealed + Data(count: 10))
        got = await failure(backend)
        XCTAssertEqual(got, .damaged)
    }

    func testACancelledDownloadEndsAndLeavesNothing() async throws {
        let link = await connect(["fileTransfer"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let object = try prepared()
        link.answer("file.prepare", .success(object.reply))
        link.hold("file.prepare")
        FakeServer.on(route, 200, data: object.sealed)
        let task = Task { try await backend.media(ref) { _ in } }
        await until("the request") { !link.requests("file.prepare").isEmpty }
        task.cancel()
        link.release("file.prepare")
        do {
            _ = try await task.value
            XCTFail("it was cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertTrue(FakeServer.calls(route).isEmpty)
    }

    func testAComputerWithoutFileTransferIsToUpdate() async {
        let link = await connect(["mentionedFiles"])
        let backend = LinkBackend(model: model)
        defer { backend.close() }
        let got = await failure(backend)
        XCTAssertEqual(got, .notOffered)
        XCTAssertTrue(link.requests("file.prepare").isEmpty)
    }
}
