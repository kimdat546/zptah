import XCTest
@testable import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// The sessions Monos started, in the Sessions tab and the search (capability `monoSessions`).
@MainActor
final class MonoSessionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func card(_ id: String, mono: String? = nil, busy: Bool = false, waiting: String? = nil, minutes: Double = 1) -> [String: Any] {
        var card: [String: Any] = ["id": id, "title": "Task \(id)", "projectId": "p", "branch": "main", "harness": "claude", "busy": busy, "updatedAt": (now.timeIntervalSince1970 - minutes * 60) * 1000]
        card["monoId"] = mono
        card["waiting"] = waiting
        return card
    }

    private func workspace(_ sessions: [[String: Any]], monos: Any? = nil) -> Wire.Workspace {
        var json: [String: Any] = ["projects": [["id": "p", "name": "web"]], "monos": [["id": "m", "name": "Pixel"]], "sessions": sessions]
        json["monoSessions"] = monos
        return Wire.workspace(json)
    }

    private func store(_ workspace: Wire.Workspace) -> AppStore {
        let store = AppStore(computer: Computer(name: "Mac", status: .online, canControl: true))
        store.monos = workspace.monos
        store.sessions = workspace.sessions
        store.monoSessions = workspace.listedMonoSessions + (workspace.monoSessions ?? [])
        return store
    }

    private func sections(_ store: AppStore, _ filter: SessionFilter = SessionFilter()) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: SessionList.sections(store.allSessions, folders: [], filter: filter, now: now).map { ($0.id, $0.sessions.map(\.id)) })
    }

    func testACardNamesItsMonoItsProjectAndItsState() throws {
        let sessions = try XCTUnwrap(workspace([], monos: [card("a", mono: "m", busy: true), card("b", mono: "m", waiting: "question"), card("c", mono: "m")]).monoSessions)
        XCTAssertEqual(sessions.map(\.status), [.working, .needsYou, .idle])
        XCTAssertEqual(sessions.map(\.monoId), ["m", "m", "m"])
        XCTAssertEqual(sessions.first?.subtitle, "web · main")
        XCTAssertEqual(store(workspace([], monos: [card("a", mono: "m")])).monoSessions.map { store(workspace([])).starter(of: $0) }, ["Pixel"])
    }

    func testMissingIsNotTheSameAsNone() {
        XCTAssertNil(workspace([]).monoSessions, "not known")
        XCTAssertNil(workspace([], monos: NSNull()).monoSessions)
        XCTAssertEqual(workspace([], monos: [[String: Any]]()).monoSessions, [], "none")
    }

    func testEachSessionIsThereOnceAndHomeKeepsTheUsersOwn() {
        let read = workspace([card("own"), card("shown", mono: "m")], monos: [card("shown", mono: "m"), card("hidden", mono: "m"), card("hidden", mono: "m"), card("own", mono: "m")])
        XCTAssertEqual(read.monoSessions?.map(\.id), ["hidden"])
        let store = store(read)
        XCTAssertEqual(store.sessions.map(\.id), ["own"], "what Home shows")
        XCTAssertEqual(store.allSessions.map(\.id), ["own", "shown", "hidden"])
        store.monoSessions.append(store.sessions[0])
        XCTAssertEqual(store.allSessions.map(\.id), ["own", "shown", "hidden"])
    }

    func testTheFiltersFindAndCountThem() {
        let store = store(workspace([card("own", busy: true, minutes: 5), card("rest", minutes: 3)],
                                    monos: [card("works", mono: "m", busy: true, minutes: 2), card("asks", mono: "m", waiting: "approval", minutes: 9), card("done", mono: "m", minutes: 4)]))
        XCTAssertEqual(sections(store), ["needs-you": ["asks"], "today": ["works", "rest", "done", "own"]], "by time, among the others")
        XCTAssertEqual(sections(store, SessionFilter(workingOnly: true)), ["today": ["works", "own"]])
        XCTAssertEqual(sections(store, SessionFilter(project: "web")).values.flatMap { $0 }.count, 5)
        XCTAssertEqual(sections(store, SessionFilter(project: "other")), [:])
        XCTAssertEqual(sections(store, SessionFilter(hiddenAgents: ["claude"])), [:])
        XCTAssertEqual(SearchResults("task a", scope: .sessions, monos: [], sessions: store.allSessions, projects: []).sessions.map(\.id), ["asks"])
    }

    /// Rows of the same time must not swap places when one of them moves between the two lists.
    func testTheOrderDoesNotDependOnWhichListASessionIsIn() {
        let a = card("a", mono: "m"), b = card("b", mono: "m"), c = card("c")
        let one = sections(store(workspace([c, a], monos: [b]))), other = sections(store(workspace([b, c], monos: [a])))
        XCTAssertEqual(one, other)
    }

    func testASessionThatLeftTheListIsStillKnown() {
        let store = store(workspace([], monos: [card("a", mono: "m", busy: true)]))
        let ref = ChatRef(.session, id: "a", title: "Old name")
        store.open(ref)
        store.monoSessions = []
        XCTAssertTrue(store.allSessions.isEmpty)
        XCTAssertEqual(store.title(of: ref), "Task a")
        XCTAssertEqual(store.session("a")?.projectRef.projectId, "p", "its files can still be opened")
        XCTAssertEqual(store.path, [.chat(ref)])
        XCTAssertNil(store.session("never"))
    }

    func testAPageHasThemOnlyWhenAsked() {
        let json: [String: Any] = ["sessions": [card("a"), card("b", mono: "m")], "hasMore": true]
        let project = ProjectSummary(id: "p", name: "web")
        XCTAssertEqual(Wire.sessionPage(json, project: project).sessions.map(\.id), ["a"])
        let all = Wire.sessionPage(json, project: project, monos: true)
        XCTAssertEqual(all.sessions.map(\.id), ["a", "b"])
        XCTAssertEqual(all.sessions.last?.monoId, "m")
        XCTAssertEqual(all.ids, ["a", "b"])
    }
}
