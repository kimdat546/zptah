import XCTest
@testable import ZptahSampleData
@testable import ZptahUI
@testable import ZptahWire

/// Files named in a chat, what a turn did, and the user's own messages.
@MainActor
final class ChatExtrasTests: XCTestCase {
    // MARK: Files

    func testPathsInCodeAreFound() {
        for (code, path) in [
            ("src/auth/session.ts", "src/auth/session.ts"), ("src/auth/session.ts:12", "src/auth/session.ts"), ("a/b.swift:12:3", "a/b.swift"),
            ("README.md", "README.md"), ("docs/x.md#L10-L20", "docs/x.md"), ("/Users/me/notes.txt", "/Users/me/notes.txt"), ("~/plan.md", "~/plan.md"),
            ("Dockerfile", "Dockerfile"), ("ci/Makefile", "ci/Makefile"), (".gitignore", ".gitignore"), ("app/[id]/page.tsx", "app/[id]/page.tsx"),
            ("C:\\work\\a.cs", "C:\\work\\a.cs"), ("docs/hướng-dẫn.md", "docs/hướng-dẫn.md"), ("foo.test.ts", "foo.test.ts"),
        ] {
            XCTAssertEqual(FileLink.path(inCode: code), path, code)
        }
    }

    func testOrdinaryCodeIsNoLink() {
        for code in [
            "console.log", "Math.log", "foo.bar", "user.name", "array.map", "res.json", "Node.js", "npm test", "git log", "x = a.ts", "*.swift", "src/**/*.ts",
            "https://example.com/a.html", "mailto:me@example.com", "../secrets.md", "a/../b.md", "//host/a.md", "src/", "main", "origin/main", "v1.2.3", "10.0.0.1",
            "application/json", "foo(bar.ts)", "$HOME/a.ts", "{a.ts}", "a.m", ".ts", "", "license", "String.count", "key:value.md", String(repeating: "a", count: 300) + ".md",
        ] {
            XCTAssertNil(FileLink.path(inCode: code), code)
        }
    }

    func testAPathSurvivesItsAddress() throws {
        for path in ["src/a.ts", "/tmp/50%.md", "C:\\work\\a.cs", "app/[id]/page.tsx", "docs/hướng-dẫn.md", "a+b.md"] {
            XCTAssertEqual(FileLink.path(of: try XCTUnwrap(FileLink.url(path), path)), path)
        }
        XCTAssertEqual(FileLink.path(of: URL(string: "file:///tmp/a.md")!), "/tmp/a.md")
        XCTAssertEqual(FileLink.path(of: URL(string: "src/a.ts:12")!), "src/a.ts")
        XCTAssertEqual(FileLink.path(of: URL(string: "src/a.ts#L12")!), "src/a.ts")
        XCTAssertEqual(FileLink.path(of: URL(string: "notes.md:12")!), "notes.md")
        for other in ["mailto:me@example.com", "tel:12", "shortcuts://run", "javascript:1", "#top"] { XCTAssertNil(FileLink.path(of: URL(string: other)!), other) }
    }

    func testAFileInCodeIsALinkOnlyWhereItOpens() {
        let text = "See `src/a.ts:3`, `console.log` and [docs](https://example.com)."
        let content = MarkdownContent(text)
        XCTAssertEqual(content.inline(text).runs.compactMap(\.link), [URL(string: "src/a.ts")!, URL(string: "https://example.com")!])
        XCTAssertEqual(content.inline(text, files: false).runs.compactMap(\.link), [URL(string: "https://example.com")!])
        XCTAssertEqual(String(content.inline(text, files: false).characters), "See src/a.ts:3, console.log and docs.")
    }

    func testWhyAFileOfAChatDoesNotOpen() {
        for (code, failure) in [
            ("path_denied", FileFailure.hidden), ("forbidden", .outside), ("not_found", .missing), ("too_large", .tooLarge(megabytes: nil)), ("busy", .busy), ("else", .unreadable),
        ] {
            XCTAssertEqual(FileFailure.mentioned(code: code, message: "x"), failure)
            XCTAssertFalse(failure.localizedDescription.contains("FileFailure"), "words, not a type")
        }
    }

    func testTextIsCutAndBinaryIsNoText() throws {
        XCTAssertNil(ProjectFile(named: "a", data: Data([1, 0, 2])))
        let short = try XCTUnwrap(ProjectFile(named: "a", data: Data("one\ntwo\n".utf8)))
        XCTAssertEqual(short.lines.count, 2)
        XCTAssertFalse(short.truncated)
        let long = try XCTUnwrap(ProjectFile(named: "a", data: Data(repeating: 65, count: ProjectFile.shown + 1)))
        XCTAssertTrue(long.truncated)
        XCTAssertEqual(long.text.utf8.count, ProjectFile.shown)
    }

    // MARK: What a turn did

    private func object(_ text: String) throws -> Wire.Object { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Wire.Object) }

    private func rows(_ items: String, speaker: MonoSummary? = nil) throws -> [ChatItem] {
        Wire.rows(of: try object(#"{"id":"t","items":[\#(items)]}"#), isLast: true, speaker: speaker, ref: ChatRef(.session, id: "s", title: "S"), now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testNotesAndLabelsOfATurnAreInItsActivityAndNotInTheChat() throws {
        let rows = try rows("""
        {"type":"header","id":"h","live":false,"durationMs":5000,"entries":[
          {"type":"prose","id":"r1","text":"First I look."},
          {"type":"phase","id":"p1","kind":"research","title":"Read 2 files","steps":[{"id":"1","label":"Read a.ts"},{"id":"2","label":"Read b.ts","failed":true}]},
          {"type":"prose","id":"r2","text":""},
          {"type":"prose","id":"r3","text":"Now I change it."},
          {"type":"phase","id":"p2","kind":"edit","steps":[{"id":"3","label":"Edited a.ts"}]}]},
        {"type":"text","id":"x","text":"Done"}
        """)
        XCTAssertEqual(rows.count, 2, "the chat is as long as before")
        guard case .work(let label, _, let detail?) = rows[0].content else { return XCTFail("no work line") }
        XCTAssertEqual(label, "Worked for 5s · 3 steps")
        XCTAssertEqual(detail.steps.map(\.label), ["Read 2 files", "Edited a.ts"])
        let read = detail.entries.map { entry -> String in
            switch entry {
            case .note(_, let text): text
            case .phase(let step, let calls): "\(step.label): \(calls.map { $0.label + ($0.failed ? "!" : "") }.joined(separator: ", "))"
            }
        }
        XCTAssertEqual(read, ["First I look.", "Read 2 files: Read a.ts, Read b.ts!", "Now I change it.", "Edited a.ts: Edited a.ts"])
        XCTAssertEqual(Set(detail.entries.map(\.id)).count, 4, "one id each")
    }

    func testATurnWithOnlyNotesCanBeOpened() throws {
        let rows = try rows(#"{"type":"header","id":"h","live":false,"durationMs":5000,"entries":[{"type":"prose","id":"r","text":"A note"}]}"#)
        guard case .work(_, _, let detail?) = rows.first?.content else { return XCTFail("nothing to open") }
        XCTAssertEqual(detail.entries.count, 1)
    }

    // MARK: The user's own messages

    func testTheTimeReactionAndChiefOfAnOwnMessage() throws {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let at = sent.formatted(date: .omitted, time: .shortened)
        let rows = try rows("""
        {"type":"user","id":"a","text":"One","at":1800000000000,"compact":true},
        {"type":"user","id":"b","text":"Two","at":1800000000000,"reaction":"🙌"},
        {"type":"user","id":"c","text":"Three","chiefRelay":{"proposalId":"p","instruction":"Three","chiefName":"Chief"}},
        {"type":"user","id":"d","text":"Four","chiefRelay":{"chiefName":"Chief"}}
        """)
        XCTAssertEqual(rows.map(\.content), [.user("One"), .user("Two"), .user("Three"), .user("Four")])
        XCTAssertEqual(rows.map(\.own), [.init(at: sent), .init(time: at, reaction: "🙌", at: sent), .init(via: "Chief"), nil])
    }

    func testAReactionThatComesLaterChangesTheRow() throws {
        let reader = ChatRows(), ref = ChatRef(.mono, id: "m", title: "M")
        let read = { (more: String) throws -> [ChatItem] in
            reader.rows([try self.object(#"{"id":"t","items":[{"type":"user","id":"a","text":"One"\#(more)}]}"#)], speaker: nil, ref: ref, now: .now)
        }
        XCTAssertNil(try read("").first?.own)
        XCTAssertEqual(try read(#","reaction":"👍""#).first?.own?.reaction, "👍")
    }

    // MARK: Kept on disk

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("unsent-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func files(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
    private let pixel = ChatRef(.mono, id: "m", title: "Pixel")

    func testADraftOutlivesTheAppAndGoesWhenItIsEmpty() throws {
        let folder = folder(), disk = WritingDisk(folder: folder)
        let first = WritingShelf(disk: disk, computer: "A")
        first.writing(pixel).draft = "Half a sent"
        first.writing(ChatRef(.session, id: "m", title: "Same id")).draft = "Another chat"
        first.save()
        XCTAssertEqual(files(folder).count, 1)
        let file = try XCTUnwrap(files(folder).first)
        XCTAssertEqual(try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #if !targetEnvironment(simulator)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.protectionKey] as? FileProtectionType, .completeUntilFirstUserAuthentication)
        #endif
        let second = WritingShelf(disk: disk, computer: "A")
        XCTAssertEqual(second.writing(ChatRef(.mono, id: "m", title: "Renamed")).draft, "Half a sent")
        XCTAssertEqual(WritingShelf(disk: disk, computer: "B").writing(pixel).draft, "", "another computer has its own")
        // Emptied: gone at once, without waiting for a rest.
        second.writing(pixel).draft = ""
        XCTAssertEqual(WritingShelf(disk: disk, computer: "A").writing(pixel).draft, "")
        second.writing(ChatRef(.session, id: "m", title: "")).draft = ""
        XCTAssertTrue(files(folder).isEmpty, "nothing to keep, no file")
    }

    private final class Taker: Backend {
        var refuses: String?
        func refresh() async {}
        func reread() async throws {}
        func switchComputer() {}
        func open(_ chat: ChatStore) {}
        func close(_ chat: ChatStore) {}
        func answer(_ request: ApprovalRequest, with answer: ApprovalPolicy.Answer) async throws {}
        func answer(_ question: QuestionRequest, in chat: ChatStore, with answer: QuestionAnswer?) async throws {}
        func send(_ text: String, to chat: ChatStore) async throws { if let refuses { throw SendRefused(code: refuses) } }
        func stop(_ chat: ChatStore) async throws {}
    }

    func testASentMessageIsNotKeptAndARefusedOneIs() async {
        let disk = WritingDisk(folder: folder()), backend = Taker()
        let chat = ChatStore(pixel, writing: WritingShelf(disk: disk, computer: "A").writing(pixel))
        let shelf = WritingShelf(disk: disk, computer: "A"), page = ChatStore(pixel, writing: shelf.writing(pixel))
        _ = chat
        page.draft = "Publish"
        shelf.save()
        await page.send(with: backend)
        XCTAssertEqual(WritingShelf(disk: disk, computer: "A").writing(pixel).draft, "")
        for (code, mayHaveArrived) in [("busy", false), ("timeout", true)] {
            backend.refuses = code
            page.unsent = nil
            page.draft = "Publish \(code)"
            await page.send(with: backend)
            shelf.save()
            let later = WritingShelf(disk: disk, computer: "A").writing(pixel)
            XCTAssertEqual(later.draft, "")
            XCTAssertEqual(later.unsent?.text, "Publish \(code)")
            XCTAssertEqual(later.unsent?.mayHaveArrived, mayHaveArrived)
            XCTAssertEqual(later.unsent?.lost, false, "a second try is a new message now")
        }
    }

    func testOnlyATabAndAChatAreAPlace() {
        let disk = WritingDisk(folder: folder())
        let store = AppStore(computer: Computer(name: "Studio", status: .online, canControl: true))
        store.shelf = WritingShelf(disk: disk, computer: "A")
        let place = { () -> AppStore.Place? in store.shelf.save(); return WritingShelf(disk: disk, computer: "A").lastPlace }
        store.tab = .settings
        store.path = [.vault(.list)]
        XCTAssertEqual(place(), .init(tab: "settings"), "no page of the vault")
        store.path = [.monos(.list), .chat(pixel), .monos(.details(mono: "m"))]
        XCTAssertEqual(place(), .init(tab: "settings", chat: .init(isMono: true, id: "m", title: "Pixel")))

        let next = AppStore(computer: store.computer)
        next.goBack(to: place()!)
        XCTAssertEqual(next.tab, .settings)
        XCTAssertEqual(next.path, [.chat(pixel)])
        let busy = AppStore(computer: store.computer)
        busy.path = [.vault(.list)]
        busy.goBack(to: place()!)
        XCTAssertEqual(busy.path, [.vault(.list)], "who went somewhere is left there")
    }

    func testWhatIsForgottenDoesNotComeBack() {
        let folder = folder(), disk = WritingDisk(folder: folder)
        let shelf = WritingShelf(disk: disk, computer: "A"), writing = shelf.writing(pixel)
        writing.draft = "One"
        shelf.save()
        shelf.detach()
        disk.wipe()
        writing.draft = "Two"
        shelf.save()
        XCTAssertTrue(files(folder).isEmpty)
        for id in ["A", "B"] {
            let one = WritingShelf(disk: disk, computer: id)
            one.writing(pixel).draft = id
            one.save()
        }
        disk.keep(only: ["B"])
        XCTAssertEqual(WritingShelf(disk: disk, computer: "A").writing(pixel).draft, "")
        XCTAssertEqual(WritingShelf(disk: disk, computer: "B").writing(pixel).draft, "B")
    }

    func testAnswersToQuestionsAreNotWritten() throws {
        let folder = folder(), shelf = WritingShelf(disk: WritingDisk(folder: folder), computer: "A")
        let writing = shelf.writing(pixel)
        var question = QuestionDraft(requestId: "1")
        question.answer.own = ["q": "a private answer"]
        writing.question = question
        writing.draft = "words"
        shelf.save()
        let text = String(decoding: try Data(contentsOf: try XCTUnwrap(files(folder).first)), as: UTF8.self)
        XCTAssertTrue(text.contains("words"))
        XCTAssertFalse(text.contains("private"))
    }

    // MARK: Rows that led nowhere

    func testTheCloudSaysWhyItIsNotThere() {
        let sample = SampleBackend(), store = sample.store
        store.open(.cloud)
        XCTAssertEqual(store.path, [.cloud(.instances)])
        XCTAssertNil(store.cloudGap)
        store.cloudOffer = .notOffered
        XCTAssertEqual(store.cloudGap, .notOffered)
        store.cloudOffer = .unknown
        XCTAssertEqual(store.cloudGap, .waiting)
        store.computer.status = .offline
        XCTAssertEqual(store.cloudGap, .offline)
        store.cloudOffer = .offered
        XCTAssertEqual(store.cloudGap, .offline, "offered, and nothing of it was read")
        store.cloud.list = CloudList(instances: [])
        XCTAssertNil(store.cloudGap, "what was read stays")
    }

    func testChangesOfAChatOpenTheirProjectOrSayWhyNot() {
        let sample = SampleBackend(), store = sample.store
        let session = store.sessions[0]
        XCTAssertEqual(store.projectPage(of: session.chat, .changes, title: "Changes"), .files(.project(session.projectRef, tab: .changes)))
        let gone = ChatRef(.session, id: "gone", title: "Gone")
        XCTAssertEqual(store.projectPage(of: gone, .changes, title: "Changes"), .unavailable(title: "Changes", reason: "Studio Mac does not list this session now. Open it there."))
        for mono in store.monos {
            let copies = Set(sample.sessions(of: mono.id).map(\.projectRef))
            switch store.projectPage(of: mono.chat, .git, title: "Pull request") {
            case .files(.project(let ref, tab: .git)): XCTAssertEqual(copies, [ref])
            case .unavailable: XCTAssertNotEqual(copies.count, 1)
            default: XCTFail("a page that is not there yet")
            }
        }
    }
}
