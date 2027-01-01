import XCTest
import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// Part 3.6: the memory file, the pages the computer sends, and which browser changes widen access.
final class MonoTests: XCTestCase {
    private func object(_ text: String) throws -> Wire.Object { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Wire.Object) }

    /// As `Mono::normalize` of the computer counts: trimmed, then Unicode scalars.
    func testTheNameOfAMonoIsCountedAsTheComputerCounts() {
        XCTAssertTrue(MonoName.canSave(String(repeating: "a", count: 40)))
        XCTAssertFalse(MonoName.canSave(String(repeating: "a", count: 41)))
        XCTAssertTrue(MonoName.canSave("  \(String(repeating: "a", count: 40))\n "))
        XCTAssertFalse(MonoName.canSave(" \u{3000} "))
        // One character on screen, seven to the computer.
        XCTAssertEqual(MonoName.length("👨‍👩‍👧‍👦"), 7)
        XCTAssertFalse(MonoName.canSave(String(repeating: "👨‍👩‍👧‍👦", count: 6)))
        // A decomposed accent counts as two, as there.
        XCTAssertEqual(MonoName.length("e\u{301}"), 2)
        XCTAssertNil(MonoName.tooLong("Pixel"))
        XCTAssertEqual(MonoName.tooLong(String(repeating: "a", count: 46)), "Too long: 46 of 40 characters. Shorten it to save.")
    }

    func testMemoryFacts() {
        let facts = MemoryFact.parse("""
        # Memory
        Free text is not a fact.
        - 2026-12-12 · ✔ Release after a green build. · why it broke once · type decision
        - 2026-12-20 · ? Staging is slow early. · until 2027-01-01
        - ⚠ Load the seed data first.
        - ~~2026-11-01 · ✔ Struck.~~
        - Plain line
        """)
        XCTAssertEqual(facts.map(\.text), ["Release after a green build.", "Staging is slow early.", "Load the seed data first.", "Plain line"])
        XCTAssertEqual(facts.map(\.confidence), [.confirmed, .unverified, .disputed, nil])
        XCTAssertEqual(facts.map(\.meta), ["Decision · Dec 12", "Dec 20", "", ""])
    }

    func testBoardLanes() throws {
        let board = Wire.board(try object("""
        {"items":[{"id":"a","title":"A","state":"doing","needsUser":true,"priority":"high"},
                  {"id":"b","title":"B","state":"waiting","waitingOn":"review"},
                  {"id":"c","title":"C","state":"dropped"},
                  {"id":"d","title":"D"},
                  {"title":"no id"}],"open":3,"closed":1}
        """))
        XCTAssertEqual(board.tasks.map(\.lane), [.needsYou, .waiting, .closed, .todo])
        XCTAssertEqual(board.tasks.map(\.line), ["Waiting for you · high priority", "Waits on review", "Dropped", "Normal priority"])
        XCTAssertEqual([board.open, board.closed], [3, 1])
    }

    func testBrowserPage() throws {
        let browser = try XCTUnwrap(Wire.browser(try object("""
        {"setting":{"enabled":true,"profileId":"p","profileName":"Own","trust":"something-new"},"profiles":[{"id":"p","name":"Own"}]}
        """)))
        XCTAssertEqual(browser.trust, .readOnly, "a level this app does not know reads as the narrowest")
        XCTAssertNil(Wire.browser(try object("{}")))
    }

    func testWhatAsksForAPasskey() {
        var browser = MonoBrowser(enabled: true, trust: .act)
        XCTAssertFalse(MonoBrowserChange.enabled(false).raises(browser))
        XCTAssertTrue(MonoBrowserChange.enabled(true).raises(browser))
        XCTAssertTrue(MonoBrowserChange.trust(.fullAuto).raises(browser))
        XCTAssertTrue(MonoBrowserChange.turnOn(profile: "p").raises(browser))
        XCTAssertFalse(MonoBrowserChange.trust(.readOnly).raises(browser))
        XCTAssertFalse(MonoBrowserChange.block("https://a.example").raises(browser))
        XCTAssertTrue(MonoBrowserChange.unblock("https://a.example").raises(browser))
        XCTAssertFalse(MonoBrowserChange.allow("https://a.example").raises(browser), "the first one narrows")
        browser.allowed = ["https://a.example"]
        XCTAssertTrue(MonoBrowserChange.allow("https://b.example").raises(browser))
        XCTAssertTrue(MonoBrowserChange.disallow("https://a.example").raises(browser), "no list means any site")
    }

    func testTurningOnIsOneChangeAndFullAutoSaysItWasConfirmed() {
        let profiles = [MonoBrowser.Profile(id: "p1", name: "One"), .init(id: "p2", name: "Two")]
        let after = MonoBrowser(enabled: false, profiles: profiles).applying(.turnOn(profile: "p2"))
        XCTAssertTrue(after.enabled)
        XCTAssertEqual(after.profileName, "Two")
        XCTAssertTrue(after.has(.turnOn(profile: "p2")))
        XCTAssertFalse(after.has(.turnOn(profile: "p1")))
        XCTAssertEqual(Wire.browserParams(.turnOn(profile: "p2"), after).keys.sorted(), ["enabled", "profileId"])
        XCTAssertEqual(Wire.browserParams(.trust(.fullAuto), after)["confirmFullAuto"] as? Bool, true)
        XCTAssertNil(Wire.browserParams(.trust(.act), after)["confirmFullAuto"])
    }

    private let several = MonoBrowser(enabled: true, profileId: "a", profileName: "One", allowedProfileIds: ["a", "b"],
                                      profiles: [.init(id: "a", name: "One"), .init(id: "b", name: "Two"), .init(id: "c", name: "Three")])

    func testOnlyAComputerThatSendsTheListAllowsSeveral() throws {
        let old = try XCTUnwrap(Wire.browser(try object(#"{"setting":{"enabled":true,"profileId":"a"},"profiles":[]}"#)))
        XCTAssertNil(old.allowedProfileIds)
        let new = try XCTUnwrap(Wire.browser(try object(#"{"setting":{"enabled":true,"profileId":"a","allowedProfileIds":["a","gone"]},"profiles":[{"id":"a","name":"One"}]}"#)))
        XCTAssertEqual(new.allowedProfileIds, ["a", "gone"])
        XCTAssertEqual(new.missingProfileIds, ["gone"])
        XCTAssertEqual(new.profileName(of: "gone"), "Missing profile")
        XCTAssertTrue(new.otherDefaults.isEmpty, "the default does not pass to a profile that is not there")
    }

    func testChoosingSeveralProfiles() {
        XCTAssertTrue(MonoBrowserChange.allowProfile("c").raises(several))
        XCTAssertFalse(MonoBrowserChange.removeProfile("b", newDefault: nil).raises(several))
        XCTAssertTrue(MonoBrowserChange.removeProfile("a", newDefault: "b").raises(several), "the default passes to another")
        XCTAssertTrue(MonoBrowserChange.profile("b").raises(several))

        XCTAssertEqual(several.applying(.allowProfile("c")).allowedProfileIds, ["a", "b", "c"])
        XCTAssertEqual(several.applying(.removeProfile("b", newDefault: nil)).allowedProfileIds, ["a"])
        let moved = several.applying(.removeProfile("a", newDefault: "b"))
        XCTAssertEqual([moved.profileId, moved.profileName], ["b", "Two"])
        XCTAssertEqual(moved.allowedProfileIds, ["b"])
        XCTAssertEqual(several.applying(.profile("b")).allowedProfileIds, ["b", "a"], "the default leads")
        XCTAssertTrue(several.applying(.profile("b")).has(.profile("b")))
        XCTAssertFalse(several.has(.allowProfile("c")))
        XCTAssertFalse(several.has(.removeProfile("a", newDefault: "b")))
    }

    func testTheListIsSentWhole() {
        XCTAssertEqual(Wire.browserParams(.allowProfile("c"), several)["allowedProfileIds"] as? [String], ["a", "b", "c"])
        XCTAssertNil(Wire.browserParams(.allowProfile("c"), several)["profileId"])
        XCTAssertNil(Wire.browserParams(.removeProfile("b", newDefault: nil), several)["profileId"])
        let moved = Wire.browserParams(.removeProfile("a", newDefault: "b"), several)
        XCTAssertEqual(moved["allowedProfileIds"] as? [String], ["b"])
        XCTAssertEqual(moved["profileId"] as? String, "b")
        let first = Wire.browserParams(.allowProfile("c"), MonoBrowser(enabled: false, allowedProfileIds: []))
        XCTAssertEqual(first["profileId"] as? String, "c", "the first one is the default")
        XCTAssertEqual(Wire.browserParams(.profile("b"), several).keys.sorted(), ["profileId"])
    }

    @MainActor func testARefusedProfileChangeLeavesTheOldChoice() async throws {
        let backend = SampleBackend(.full, delay: .zero)
        let store = backend.store
        let mono = store.monos[0].id
        let before = try await backend.browser(of: mono)
        backend.sampleAnswers = [.refuse]
        let refused = store.monoChange("mono/\(mono)/browser", choice: MonoBrowserChange.allowProfile("x"), failed: "The browser settings were not changed") {
            _ = try await $0.change(.allowProfile("x"), browserOf: mono)
        }
        await refused?.value
        XCTAssertEqual(store.changes.problem?.title, "The browser settings were not changed")
        let after = try await backend.browser(of: mono)
        XCTAssertEqual(after, before)
        XCTAssertNil(store.changes.choice("mono/\(mono)/browser", as: MonoBrowserChange.self))
    }

    func testUpdatesNeverCarryAccess() {
        XCTAssertEqual(Wire.updateParams(.look(MonoLook(.dino, MonoLook.violet))).keys.sorted(), ["color", "mascot"])
        XCTAssertEqual(Wire.updateParams(.addProject("p"))["addProject"] as? String, "p")
    }

    @MainActor func testADeletedMonoLeavesWithItsPagesOnlyOnceItIsGone() async {
        let store = SampleBackend(.full, delay: .zero).store
        let mono = store.monos[0], other = store.monos[1]
        store.path = [.monos(.list), .chat(mono.chat), .monos(.details(mono: mono.id)), .monos(.tasks(mono: mono.id))]
        store.monoSheet = .delete(mono)
        let task = store.delete(mono)
        XCTAssertNil(store.monoSheet)
        XCTAssertTrue(store.monos.contains(mono), "not before the computer said so")
        XCTAssertEqual(store.changes.waiting, "Deleting \(mono.name)…")
        await task?.value
        XCTAssertFalse(store.monos.contains { $0.id == mono.id })
        XCTAssertTrue(store.monos.contains { $0.id == other.id })
        XCTAssertEqual(store.path, [.monos(.list)])
        XCTAssertEqual(store.toast, "\(mono.name) was deleted")
    }
}
