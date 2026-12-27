import XCTest
@testable import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// What the computer says of how work ended (hhoangg/zptah#357). Every name is made up.
@MainActor
final class HonestResultsTests: XCTestCase {
    private func wait(_ what: String, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(10)
        while !done() {
            if Date() > end { return XCTFail("never: \(what)") }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    func testTheWireReadsAMoveAndAStopThatFailed() {
        let report = Wire.moveReport(["direction": "toCloud", "state": "running", "step": "upload", "status": "running"])
        XCTAssertEqual(report?.live, true)
        XCTAssertEqual(report?.steps.count, 7)
        XCTAssertEqual(report?.moveStep, 4)
        let ended = Wire.moveReport(["direction": "toLocal", "state": "failed", "error": "No room", "at": 1_000])
        XCTAssertEqual([ended?.live, ended?.toCloud], [false, false])
        XCTAssertEqual(ended?.error, "No room")
        XCTAssertNil(Wire.moveReport(["direction": "toCloud", "state": "somethingNew"]), "never guessed")
        let list = Wire.cloudList(["instances": [["kind": "sandbox", "instance": "box", "state": "available", "stopError": "Refused"]]])
        XCTAssertEqual(list.instances.first?.stopError, "Refused")
    }

    func testAStopThatFailedAnswersTheRequest() {
        let state = CloudPageState()
        state.actions["sandbox/box"] = CloudAction(.stop, until: .distantFuture)
        state.observe("sandbox/box", .available, stopError: "Refused")
        XCTAssertNil(state.actions["sandbox/box"])
        state.actions["sandbox/box"] = CloudAction(.resume, until: .distantFuture)
        state.observe("sandbox/box", .stopped, stopError: "Refused")
        XCTAssertNotNil(state.actions["sandbox/box"], "a start is not a stop")
    }

    func testOnlyAStopTheComputerCallsStoppedIsStopped() async throws {
        let store = SampleBackend().store
        store.cloud.list = CloudList(instances: [CloudInstance(kind: "sandbox", instance: "box", name: "box", state: .available, stopError: "Old")])
        _ = try await store.asked(.stop, "sandbox/box") { CloudAnswer() }
        XCTAssertEqual(store.cloud.actions["sandbox/box"]?.kind, .stop, "requested, as an older computer's answer")
        XCTAssertNil(store.cloud.list?.instances[0].stopError)
        XCTAssertEqual(store.cloud.list?.instances[0].state, .available)
        _ = try await store.asked(.stop, "sandbox/box") { CloudAnswer(stopped: true) }
        XCTAssertNil(store.cloud.actions["sandbox/box"])
        XCTAssertEqual(store.cloud.list?.instances[0].state, .stopped)
    }

    func testADroppedWakeMessageKeepsItsWordsAndAsksAgain() {
        let chat = ChatStore(ChatRef(.session, id: "s", title: "S"))
        chat.writing.waking = WakingMessage(text: "Ship it", attachments: [], since: Date(), commandId: "c1")
        chat.wakeSent = true
        chat.dropped(commandId: "other", why: .wakeFailed)
        XCTAssertNil(chat.unsent)
        chat.dropped(commandId: "c1", why: .notLoaded)
        XCTAssertNil(chat.writing.waking)
        XCTAssertFalse(chat.wakeSent)
        XCTAssertEqual(chat.unsent?.text, "Ship it")
        XCTAssertEqual(chat.unsent?.wake, false)
        XCTAssertEqual(chat.unsent?.mayHaveArrived, false)
        XCTAssertEqual(chat.unsent?.problems.first?.message, DroppedReason.notLoaded.words)
        chat.dropped(commandId: "c1", why: .wakeFailed)
        XCTAssertEqual(chat.unsent?.problems.first?.message, DroppedReason.notLoaded.words, "a repeated frame changes nothing")
    }

    func testAMessageWhoseAnswerWasLostIsKnownNotToHaveGone() {
        let chat = ChatStore(ChatRef(.session, id: "s", title: "S"))
        var held = UnsentMessage(text: "Ship it", problems: [.of("timeout", computer: "Studio")])
        held.wake = true
        held.lost = true
        held.commandId = "c1"
        chat.unsent = held
        chat.dropped(commandId: "c1", why: .wakeFailed)
        XCTAssertEqual(chat.unsent?.mayHaveArrived, false)
        XCTAssertEqual(chat.unsent?.wake, false)
    }

    func testADenialStandsUntilThisPhoneAsksAgain() async {
        let backend = SampleBackend()
        let store = backend.store
        store.computer.canControl = false
        store.controlDenied(false)
        store.controlDenied(true)
        XCTAssertEqual(store.controlAsk, .denied)
        XCTAssertEqual(store.controlButton, "Ask again")
        XCTAssertEqual(store.controlWords, "Control was denied on \(store.computer.name).")
        await store.readControlAsk()
        XCTAssertEqual(store.controlAsk, .denied)
        store.askForControl()
        await wait("asked again") { store.controlAsk == .waiting }
        store.controlDenied(true)
        XCTAssertEqual(store.controlAsk, .waiting, "the denial that stood is not the answer to this request")
        store.controlDenied(false)
        store.controlDenied(true)
        XCTAssertEqual(store.controlAsk, .denied)
    }

    func testTheShareSheetReadsTheCodeForStillWorking() {
        XCTAssertEqual(ShareOutcome.desktop(code: "in_progress", message: "x"), .unknown)
        XCTAssertEqual(ShareOutcome.desktop(code: nil, message: "Desktop is still working on this; try again"), .unknown)
        XCTAssertEqual(ShareOutcome.desktop(code: "busy", message: "Desktop is still working"), .refused("Desktop is still working"))
    }

    func testAnArchiveRefusedForABusyInstanceSaysWhy() async {
        let backend = SampleBackend()
        backend.sampleArchiveBusy = true
        let store = backend.store
        guard let session = store.sessions.first else { return XCTFail("no session") }
        store.cloud.stopLimit = .milliseconds(10)
        store.archiveCloud(session, stop: true)
        await wait("told") { store.changes.problem != nil }
        XCTAssertEqual(store.changes.problem?.title, "The session was not archived")
        XCTAssertEqual(store.changes.problem?.message.contains("Nothing was archived"), true)
        XCTAssertTrue(store.sessions.contains { $0.id == session.id })
    }

    func testEveryReasonOfADroppedMessageSaysWhatItMayCost() {
        XCTAssertEqual(DroppedReason("not_loaded"), .notLoaded)
        XCTAssertEqual(DroppedReason("wake_unfinished"), .wakeUnfinished)
        XCTAssertEqual(DroppedReason("something_new"), .wakeFailed)
        XCTAssertEqual(DroppedReason(nil), .wakeFailed)
        for reason in [DroppedReason.wakeFailed, .notLoaded, .wakeUnfinished] { XCTAssertTrue(reason.words.contains("cost"), reason.words) }
    }

    func testAStopWarningIsShownOnAnInstanceWithoutSessionsAndStopStays() {
        let list = Wire.cloudList(["instances": [["kind": "sandbox", "instance": "box", "state": "available", "sessions": [] as [Any],
                                                  "stopError": "Refused", "stopWarning": "It may wake again"]]])
        guard let instance = list.instances.first else { return XCTFail("not listed") }
        XCTAssertEqual(instance.name, "box")
        let row = CloudRow(instance, nil, unknown: false, computer: "Studio")
        XCTAssertEqual(row.notes, ["The stop failed: Refused", "It may wake again", "No session this phone can see uses it."])
        XCTAssertEqual(row.buttons, [.stop])
    }

    func testAWarningEndsTheRequestSoStopCanBeAskedAgain() async {
        let backend = SampleBackend()
        let store = backend.store
        store.cloud.actions["sandbox/box"] = CloudAction(.stop, until: .distantFuture)
        store.cloud.list = CloudList(instances: [CloudInstance(kind: "sandbox", instance: "box", name: "box", state: .available)])
        backend.sampleCloud = CloudList(instances: [CloudInstance(kind: "sandbox", instance: "box", name: "box", state: .available, stopWarning: "Again")])
        await store.readCloud()
        XCTAssertNil(store.cloud.actions["sandbox/box"])
    }

    func testTheWarningOfAStopStaysOnThePage() {
        let store = SampleBackend().store
        store.tell(CloudAnswer(warning: "It may wake again", stopped: true))
        XCTAssertEqual(store.toast, "The instance has stopped")
        XCTAssertEqual(store.changes.problem?.message, "It may wake again")
    }

    func testAHiddenEndingAndADroppedMessageSurviveARestart() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ref = ChatRef(.session, id: "s", title: "S")
        let ended = MoveReport(toCloud: true, state: .done, at: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000))
        let first = WritingShelf(disk: WritingDisk(folder: folder), computer: "A")
        let chat = ChatStore(ref, writing: first.writing(ref))
        chat.moveReport = ended
        chat.hideMove()
        chat.writing.waking = WakingMessage(text: "Ship it", attachments: [], since: Date(), commandId: "c1")
        XCTAssertNil(ChatStore(ref, writing: first.writing(ref)).shownMove)
        first.save()
        let again = ChatStore(ref, writing: WritingShelf(disk: WritingDisk(folder: folder), computer: "A").writing(ref))
        again.moveReport = ended
        XCTAssertNil(again.shownMove, "still put away")
        again.moveReport = MoveReport(toCloud: false, state: .done, at: ended.at)
        XCTAssertNotNil(again.shownMove, "another ending is shown")
        XCTAssertEqual(again.unsent?.mayHaveArrived, true)
        again.dropped(commandId: "c1", why: .notLoaded)
        XCTAssertEqual(again.unsent?.text, "Ship it")
        XCTAssertEqual(again.unsent?.mayHaveArrived, false)
        XCTAssertEqual(again.unsent?.problems.first?.message, DroppedReason.notLoaded.words)
    }
}
