import XCTest
@testable import ZptahSampleData
@testable import ZptahUI

/// From the tap to the end of a change: the same for every screen. Every name is made up.
@MainActor
final class WaitingTests: XCTestCase {
    private var store = AppStore(computer: Computer(name: "Studio", status: .online, canControl: true))

    override func setUp() async throws {
        store = AppStore(computer: Computer(name: "Studio", status: .online, canControl: true))
    }

    /// Holds a change open until the test lets it go.
    @MainActor private final class Gate {
        private(set) var asked = 0
        private var waiting: CheckedContinuation<Void, any Error>?
        func wait() async throws {
            asked += 1
            try await withCheckedThrowingContinuation { waiting = $0 }
        }
        func open(_ error: (any Error)? = nil) {
            if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
            waiting = nil
        }
    }

    private func until(_ what: String, _ met: () -> Bool) async {
        for _ in 0..<1000 where !met() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(met(), what)
    }

    // MARK: The shared behaviour

    func testAChangeWaitsFromTheTapAndIsSaidWhenConfirmed() async {
        let gate = Gate(), control = UUID()
        var value = "old"
        let task = Touched.$control.withValue(control) {
            store.perform("k", choice: "new", done: "Saved", failed: "Not saved", applied: { value = "new" }) { try await gate.wait() }
        }
        // Nothing awaited yet: this is what the first frame after the tap has.
        XCTAssertTrue(store.changes.isRunning(from: control), "the touched control waits")
        XCTAssertFalse(store.changes.isRunning(from: UUID()), "no other one does")
        XCTAssertEqual(store.changes.choice("k", as: String.self), "new", "the choice shows")
        XCTAssertEqual(value, "old", "and is not kept as if it were confirmed")
        XCTAssertNil(store.toast)
        await until("asked") { gate.asked == 1 }
        gate.open()
        await task?.value
        XCTAssertEqual(value, "new")
        XCTAssertFalse(store.changes.isRunning("k"))
        XCTAssertEqual(store.toast, "Saved")
        XCTAssertNil(store.changes.problem)
    }

    func testARefusedChangeGoesBackAndCanBeTriedAgain() async {
        var tries = 0, value = "old"
        await store.perform("k", choice: "new", done: "Saved", failed: "Not saved", applied: { value = "new" }) {
            tries += 1
            if tries == 1 { throw SendRefused(code: "busy", message: "It is busy.") }
        }?.value
        XCTAssertNil(store.changes.choice("k", as: String.self), "the old value is back")
        XCTAssertEqual(value, "old")
        XCTAssertNil(store.toast)
        XCTAssertEqual(store.changes.problem?.title, "Not saved")
        XCTAssertEqual(store.changes.problem?.message, "It is busy.")
        XCTAssertEqual(store.changes.problem?.action, "Try again")
        store.changes.problem?.run?()
        XCTAssertNil(store.changes.problem, "a new try takes the old message away")
        XCTAssertEqual(store.changes.choice("k", as: String.self), "new")
        await until("done") { value == "new" }
        XCTAssertEqual(tries, 2)
    }

    func testASecondTryWaitsOnTheControlOfTheFirst() async {
        let gate = Gate(), control = UUID(), notice = UUID()
        var tries = 0
        await Touched.$control.withValue(control) {
            store.perform("k", failed: "Not saved") {
                tries += 1
                if tries == 1 { throw SendRefused(code: "busy") }
                try await gate.wait()
            }
        }?.value
        Touched.$control.withValue(notice) { store.changes.problem?.run?() }
        XCTAssertTrue(store.changes.isRunning(from: control))
        XCTAssertFalse(store.changes.isRunning(from: notice))
        await until("asked") { gate.asked == 1 }
        gate.open()
    }

    func testASecondTapDoesNothing() async {
        let gate = Gate()
        let first = store.perform("k", failed: "") { try await gate.wait() }
        XCTAssertNil(store.perform("k", failed: "") { try await gate.wait() })
        await until("asked") { gate.asked > 0 }
        XCTAssertEqual(gate.asked, 1)
        XCTAssertNotNil(store.perform("other", failed: "") {}, "the rest can still be used")
        gate.open()
        await first?.value
    }

    func testALostAnswerThatWasCarriedOutIsASuccess() async {
        var sent = 0, checked = 0, value = "old"
        await store.perform("k", done: "Saved", failed: "Not saved", check: { checked += 1; return true }, applied: { value = "new" }) {
            sent += 1
            throw SendRefused(code: "timeout")
        }?.value
        XCTAssertEqual([sent, checked], [1, 1], "looked at, not sent again")
        XCTAssertEqual(value, "new")
        XCTAssertEqual(store.toast, "Saved")
        XCTAssertNil(store.changes.problem)
    }

    func testALostAnswerThatWasNotCarriedOutGoesBack() async {
        var sent = 0, value = "old"
        await store.perform("k", failed: "Not saved", check: { false }, applied: { value = "new" }) {
            sent += 1
            throw SendRefused(code: "timeout")
        }?.value
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(value, "old")
        XCTAssertEqual(store.changes.problem?.action, "Try again")
    }

    func testWithoutAnAnswerToTheCheckOnlyTheCheckIsRepeated() async {
        var sent = 0, reachable = false, value = "old"
        await store.perform("k", failed: "Not saved", check: {
            if !reachable { throw SendRefused(code: "timeout") }
            return true
        }, applied: { value = "new" }) {
            sent += 1
            throw SendRefused(code: "timeout")
        }?.value
        XCTAssertEqual(store.changes.problem?.title, "Could not confirm the change")
        XCTAssertEqual(store.changes.problem?.action, "Check again")
        XCTAssertEqual(value, "old", "not shown as done")
        reachable = true
        store.changes.problem?.run?()
        await until("confirmed") { value == "new" }
        XCTAssertEqual(sent, 1, "never sent a second time")
    }

    func testALostAnswerThatCannotBeCheckedOffersNoSecondTry() async {
        await store.perform("k", failed: "Not done") { throw SendRefused(code: "timeout") }?.value
        XCTAssertEqual(store.changes.problem?.title, "No answer from Studio")
        XCTAssertNil(store.changes.problem?.action)
    }

    func testAnswersOfTheServerCanBeLostToo() {
        XCTAssertTrue(PendingChanges.isLost(URLError(.timedOut)))
        XCTAssertFalse(PendingChanges.isLost(URLError(.notConnectedToInternet)), "it never left the phone")
        XCTAssertFalse(PendingChanges.isLost(SendRefused(code: "busy")))
    }

    func testACancelledPasskeyIsNoFailure() async {
        await store.perform("k", failed: "Not done") { throw CancellationError() }?.value
        XCTAssertNil(store.changes.problem)
        XCTAssertFalse(store.changes.isRunning("k"))
    }

    func testALongWaitSaysForWhom() async {
        let gate = Gate(), control = UUID()
        store.changes.slowAfter = .milliseconds(30)
        let task = Touched.$control.withValue(control) { store.perform("k", failed: "") { try await gate.wait() } }
        XCTAssertNil(store.changes.waiting, "the control shows it; no words yet")
        await until("slow") { self.store.changes.waiting == "Waiting for Studio…" }
        gate.open()
        await task?.value
        XCTAssertNil(store.changes.waiting)
    }

    func testAChangeWhoseSheetClosedIsSaidAtOnce() async {
        let gate = Gate()
        store.changes.slowAfter = .milliseconds(30)
        let task = store.perform("k", doing: "Archiving the session", failed: "") { try await gate.wait() }
        XCTAssertEqual(store.changes.waiting, "Archiving the session…")
        await until("slow") { self.store.changes.waiting == "Archiving the session. Waiting for Studio…" }
        gate.open()
        await task?.value
    }

    func testWhatAButtonAsksForWaitsToo() async {
        let gate = Gate(), control = UUID()
        Touched.$control.withValue(control) { store.wait("read") { try? await gate.wait() } }
        XCTAssertTrue(store.changes.isRunning(from: control))
        store.wait("read") { XCTFail("a second tap") }
        await until("asked") { gate.asked == 1 }
        gate.open()
        await until("ended") { !self.store.changes.isRunning(from: control) }
    }

    // MARK: The model of a Mono

    private func mono(_ answers: SampleAnswer...) async throws -> (SampleBackend, ChatStore, new: SessionChange, old: String) {
        let backend = SampleBackend()
        backend.sampleAnswers = answers
        let mono = try XCTUnwrap(backend.store.monos.first)
        let box = ChatStore(mono.chat)
        try await backend.loadCatalog(box)
        backend.setSample(box)
        let catalog = try XCTUnwrap(box.catalog)
        let other = try XCTUnwrap(catalog.models.first { $0.id != catalog.model })
        return (backend, box, .model(id: other.id, harness: other.harness), catalog.model)
    }

    private func model(_ change: SessionChange) -> String { if case .model(let id, _) = change { id } else { "" } }

    func testTheModelOfAMonoShowsAtOnceAndStays() async throws {
        let (backend, box, change, old) = try await mono(.ok)
        let task = backend.store.configure(change, in: box)
        XCTAssertEqual(backend.store.catalog(of: box)?.model, model(change), "chosen")
        XCTAssertEqual(box.catalog?.model, old, "not confirmed")
        XCTAssertTrue(backend.store.changes.isRunning(box.key("runs")))
        XCTAssertNil(backend.store.configure(change, in: box), "one at a time")
        await task?.value
        XCTAssertEqual(box.catalog?.model, model(change))
        XCTAssertEqual(backend.sampleAsked, 1)
        XCTAssertNil(backend.store.changes.problem)
    }

    func testARefusedModelGoesBack() async throws {
        let (backend, box, change, old) = try await mono(.refuse, .ok)
        await backend.store.configure(change, in: box)?.value
        XCTAssertEqual(backend.store.catalog(of: box)?.model, old)
        XCTAssertEqual(backend.store.changes.problem?.title, "The model was not changed")
        backend.store.changes.problem?.run?()
        await until("changed") { box.catalog?.model == self.model(change) }
    }

    func testAModelWhoseAnswerWasLostIsLookedUp() async throws {
        let (done, box, change, _) = try await mono(.lostButDone)
        await done.store.configure(change, in: box)?.value
        XCTAssertEqual(box.catalog?.model, model(change))
        XCTAssertNil(done.store.changes.problem)

        let (lost, other, again, old) = try await mono(.lost)
        await lost.store.configure(again, in: other)?.value
        XCTAssertEqual(lost.store.catalog(of: other)?.model, old)
        XCTAssertEqual(lost.store.changes.problem?.action, "Try again")

        let (silent, third, last, before) = try await mono(.silent)
        await silent.store.configure(last, in: third)?.value
        XCTAssertEqual(silent.store.catalog(of: third)?.model, before)
        XCTAssertEqual(silent.store.changes.problem?.action, "Check again")
        XCTAssertEqual([done.sampleAsked, lost.sampleAsked, silent.sampleAsked], [1, 1, 1], "none was sent twice")
    }

    func testTheOpenChatOfTheMonoShowsTheNewModel() async throws {
        let (backend, box, change, _) = try await mono(.ok)
        let open = ChatStore(box.ref)
        open.catalog = box.catalog
        backend.store.connect(open, on: .chat(box.ref))
        await backend.store.configure(change, in: box)?.value
        XCTAssertEqual(open.catalog?.model, model(change))
    }

    func testASettingOfAMonoIsLaidOverUntilItIsConfirmed() async throws {
        let backend = SampleBackend()
        backend.sampleAnswers = [.lostButDone, .refuse]
        let id = try XCTUnwrap(backend.store.monos.first).id
        let task = backend.store.updateMono(id, [.name("Comet")], failed: "Not saved")
        XCTAssertEqual(backend.store.chosen(for: id), [.name("Comet")])
        XCTAssertNotEqual(backend.store.mono(id)?.name, "Comet")
        await task?.value
        XCTAssertEqual(backend.store.mono(id)?.name, "Comet")
        XCTAssertNil(backend.store.changes.problem)
        await backend.store.updateMono(id, [.heartbeat(60)], failed: "Not saved")?.value
        XCTAssertEqual(backend.store.chosen(for: id), [])
        XCTAssertEqual(backend.store.changes.problem?.title, "Not saved")
    }
}
