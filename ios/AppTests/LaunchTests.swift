import UIKit
import XCTest
import ZptahShared
import ZptahUI
@testable import Zptah

/// The loading screen of a cold start: when it shows, and when it gives way.
@MainActor
final class LaunchTests: XCTestCase {
    private var models: [AppModel] = []
    private var links: [FakeLink] = []
    private let server = "https://zptah.test"
    private let key = Data(repeating: 7, count: 32)

    override func setUp() async throws {
        FakeServer.reset()
        WorkerAPI.testProtocols = [FakeServer.self]
        for name in ["deviceId", "owner", "lastDesktopId", "lastHandle", "keepAlive", "onboarded"] { UserDefaults.standard.removeObject(forKey: name) }
        UserDefaults.standard.set(server, forKey: "baseURL")
        UserDefaults.standard.set(true, forKey: "onboarded")
        UserDefaults.standard.set("A", forKey: "lastDesktopId")
        for account in try Keychain().accounts() { try Keychain().remove(account) }
        SessionCookie.store("cookie-1", from: server)
        UserDefaults.standard.set("u1", forKey: "owner")
        FakeServer.on("GET /api/me", 200, ["user": ["id": "u1", "handle": "u1"], "recoveryAckAt": 1, "recoveryCodesLeft": 10, "recoveryOnly": false])
        FakeServer.on("POST /api/devices", 200, ["deviceId": "device-1"])
        FakeServer.on("GET /api/desktops/A", 200, ["publicKey": Base64URL.encode(key), "fingerprint": keyFingerprint(publicKey: key)])
        FakeServer.on("POST /api/desktops/A/grants", 200, ["grant": ["state": "confirmed"]])
        FakeServer.on("GET /api/desktops", 200, ["desktops": [["id": "A", "name": "Mac A"]]])
        links = []
    }

    override func tearDown() async throws {
        models.forEach { $0.disconnect() }
        models = []
        WorkerAPI.testProtocols = []
        UserDefaults.standard.removeObject(forKey: "onboarded")
    }

    private func newModel() -> AppModel {
        let model = AppModel()
        model.makeLink = { [unowned self] config, listener in
            let link = FakeLink(config, listener)
            self.links.append(link)
            return link
        }
        models.append(model)
        return model
    }

    /// A cold start as far as the link to the computer shown last.
    private func started() async -> (AppModel, FakeLink) {
        let model = newModel()
        XCTAssertTrue(model.launching)
        XCTAssertEqual(model.launchStatus, "Loading")
        await model.loadDesktops()
        await until("a link") { !links.isEmpty }
        await settle()
        return (model, links.last!)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield(); try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    func testItStaysUntilHomeHasItsList() async {
        let (model, link) = await started()
        XCTAssertTrue(model.launching)
        XCTAssertEqual(model.launchStatus, "Connecting to Mac A")
        link.answer("workspace.list", .success("{}"))
        link.hold("workspace.list")
        link.listener.onStatus(status: .confirmed(permission: "control"))
        await until("asked for the list") { !link.requests("workspace.list").isEmpty }
        await settle()
        XCTAssertTrue(model.launching, "connected is not yet loaded")
        XCTAssertEqual(model.launchStatus, "Loading")
        link.release("workspace.list")
        await until("gone") { !model.launching }
    }

    func testAListThatDoesNotComeEndsItAtTheLimit() async {
        let (model, _) = await started()
        var release: CheckedContinuation<Void, Never>?
        model.launchPause = { await withCheckedContinuation { release = $0 } }
        let limit = Task { await model.limitLaunch() }
        await until("waiting") { release != nil }
        XCTAssertTrue(model.launching)
        release?.resume()
        await limit.value
        XCTAssertFalse(model.launching)
    }

    func testAComputerThatIsOfflineEndsIt() async {
        let (model, link) = await started()
        link.listener.onPresence(online: false)
        await until("gone") { !model.launching }
    }

    func testALinkThatCannotReachTheRelayEndsIt() async {
        let (model, link) = await started()
        link.listener.onStatus(status: .offline)
        await until("gone") { !model.launching }
    }

    func testAStoppedLinkEndsIt() async {
        let (model, link) = await started()
        link.listener.onStatus(status: .stopped(reason: "revoked", message: "No access"))
        await until("gone") { !model.launching }
    }

    func testWaitingForConfirmationEndsIt() async {
        FakeServer.on("POST /api/desktops/A/grants", 200, ["grant": ["state": "pending"]])
        let model = newModel()
        await model.loadDesktops()
        await until("gone") { !model.launching }
        XCTAssertEqual(model.linkStatus, .pending)
    }

    func testAComputerListThatCannotBeReadEndsIt() async {
        FakeServer.refuse("GET /api/desktops", 500, "broken")
        let model = newModel()
        await model.loadDesktops()
        await until("gone") { !model.launching }
    }

    func testNoComputerToOpenByItselfEndsIt() async {
        UserDefaults.standard.removeObject(forKey: "lastDesktopId")
        let model = newModel()
        XCTAssertTrue(model.launching)
        await model.loadDesktops()
        await until("gone") { !model.launching }
    }

    func testASessionTheServerEndedEndsIt() async {
        let (model, link) = await started()
        link.listener.onStatus(status: .needsLogin)
        await until("gone") { !model.launching }
        XCTAssertFalse(model.signedIn)
    }

    func testASignedOutAppNeverShowsIt() {
        SessionCookie.store("", from: server)
        XCTAssertFalse(newModel().launching)
    }

    func testAnAppBeforeItsFirstRunStepsNeverShowsIt() {
        UserDefaults.standard.set(false, forKey: "onboarded")
        XCTAssertFalse(newModel().launching)
    }

    func testADeepLinkGoesStraightToItsTarget() {
        for url in ["zptah://session/abc", "zptah://mono/m1", "zptah://nowhere"] {
            let model = newModel()
            XCTAssertTrue(model.launching)
            model.handle(url: URL(string: url)!)
            XCTAssertFalse(model.launching, url)
        }
    }

    func testANotificationGoesStraightToItsTarget() {
        let model = newModel()
        model.pendingOpen = .settings
        XCTAssertFalse(model.launching)
    }

    func testItDoesNotComeBack() async {
        let model = newModel()
        model.endLaunch()
        model.foreground()
        model.switchTo(nil)
        await settle()
        XCTAssertFalse(model.launching)
    }

    /// What iOS shows before the first frame, so that nothing flashes or jumps.
    func testTheStaticLaunchScreenHasTheColourAndTheMark() {
        let launch = Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any]
        XCTAssertEqual(launch?["UIColorName"] as? String, "LaunchBackground")
        XCTAssertEqual(launch?["UIImageName"] as? String, "LaunchMark")
        XCTAssertEqual(UIImage(named: "LaunchMark")?.size, CGSize(width: 96, height: 96))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertEqual(UIColor(named: "LaunchBackground")?.getRed(&red, green: &green, blue: &blue, alpha: &alpha), true)
        XCTAssertEqual([red, green, blue].map { Int(($0 * 255).rounded()) }, [0x13, 0x13, 0x13])
    }
}
