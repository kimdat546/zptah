import SwiftUI
import XCTest
@testable import ZptahSampleData
@testable import ZptahUI

/// "Add to chat" in the menu of selected text: what goes into the message box, and where the item is offered.
@MainActor
final class SelectionTests: XCTestCase {
    private let ref = ChatRef(.session, id: "s", title: "One")

    // The cases of `append_selection_quote` in crates/monocode-core/src/composer.rs.
    func testTheQuoteIsTheDesktops() {
        XCTAssertEqual(SelectionText.quote(" one\r\n\r\ncafé 🙂 ", after: "draft"), "draft\n\n> one\n>\n> café 🙂\n\n")
        XCTAssertEqual(SelectionText.quote("x", after: "draft\n"), "draft\n\n> x\n\n")
        XCTAssertEqual(SelectionText.quote("x", after: "draft\n\n"), "draft\n\n> x\n\n")
        XCTAssertEqual(SelectionText.quote(" \r\n ", after: "unchanged"), "unchanged")
        XCTAssertEqual(SelectionText.quote("one\rtwo", after: ""), "> one\n> two\n\n")
    }

    // The cases of crates/zptah-widgets/src/file_editor/selection.rs.
    func testAFileIsNamedAsOnTheDesktop() {
        for (path, lines, expected) in [
            ("src/FileEditor.tsx", 12...13, "@src/FileEditor.tsx (lines 12-13)"), ("src/value.ts", 7...7, "@src/value.ts (line 7)"),
            ("docs/read me.md", 3...5, "`docs/read me.md` (lines 3-5)"), ("src\\value.ts", 1...1, "@src/value.ts (line 1)"),
            ("/absolute/`file`\n.rs", 1...2, "`/absolute/'file''.rs` (lines 1-2)"), ("../escape.rs", 1...1, "`../escape.rs` (line 1)"),
            ("a@b.rs", 1...1, "`a@b.rs` (line 1)"), ("a\r\nb", 1...1, "`a''b` (line 1)"),
            (String(repeating: "a", count: 121), 1...1, "`" + String(repeating: "a", count: 121) + "` (line 1)"),
        ] { XCTAssertEqual(SelectionText.reference(path, lines: lines), expected) }
    }

    func testAdditionsGoAfterWhatIsTypedAndKeepTheRest() async throws {
        let backend = SampleBackend(delay: .zero)
        let chat = ChatStore(ref)
        chat.quote("Tiếng Việt có dấu 🎉👩‍👩‍👧")
        XCTAssertEqual(chat.draft, "> Tiếng Việt có dấu 🎉👩‍👩‍👧\n\n")
        chat.replyTo = "Earlier"
        chat.add([ComposerAttachment(name: "a.png", mimeType: "image/png")])
        chat.draft += "Why?"
        chat.quote("func a() {\n    b()\n}")
        chat.quote("func a() {\n    b()\n}")
        let code = "> func a() {\n>     b()\n> }\n\n"
        XCTAssertEqual(chat.draft, "> Tiếng Việt có dấu 🎉👩‍👩‍👧\n\nWhy?\n\n" + code + code, "the same words twice are kept twice")
        XCTAssertEqual(chat.replyTo, "Earlier")
        XCTAssertEqual(chat.attachments.count, 1)
        XCTAssertEqual(backend.sent, [])
        XCTAssertNil(chat.unsent)
    }

    func testAnAddedQuoteIsKeptAsADraft() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = WritingShelf(disk: WritingDisk(folder: folder), computer: "c")
        ChatStore(ref, writing: shelf.writing(ref)).quote("kept")
        shelf.save()
        XCTAssertEqual(WritingShelf(disk: WritingDisk(folder: folder), computer: "c").writing(ref).draft, "> kept\n\n")
    }

    func testALineGoesToTheChatUnderThePage() {
        let store = SampleBackend(delay: .zero).store
        let file = ProjectFile(path: "src/a.ts", text: "one\ntwo")
        store.path = [.files(.file(ProjectRef(projectId: "p", name: "p"), path: "src/a.ts"))]
        XCTAssertNil(store.addsLines(of: file), "no chat to add to")
        store.path = [.chat(ref)] + store.path
        store.page(of: ref).draft = "Look at"
        store.addsLines(of: file)?(2)
        XCTAssertEqual(store.page(of: ref).draft, "Look at\n\n@src/a.ts (line 2)\n\n")
        XCTAssertEqual(store.path, [.chat(ref)], "back in the chat")
        XCTAssertEqual(store.keyboardChat, ref)
        XCTAssertNil(SampleBackend(.readOnly).store.chatTakingSelection)
    }

    func testOnlyAnswersAreQuoted() {
        let chat = ChatStore(ref)
        chat.items = [
            ChatItem(id: "u", .user("My words")),
            ChatItem(id: "a", .text("# Big *news*\n\nA **bold** `word`\n\n- item\n\n> said\n\n| h | k |\n|---|---|\n| cell | x |\n\n```sh\nls -l\n  cd\n```")),
        ]
        for words in ["Big news", "A bold word", "item", "said", "h", "cell", "ls -l\n  cd"] { XCTAssertTrue(chat.isAnswer(words), words) }
        for words in ["My words", "rm -rf /", "bold"] { XCTAssertFalse(chat.isAnswer(words), words) }
    }

    func testALongTableIsNotSelectableAtOnce() {
        XCTAssertTrue(MarkdownTable.isSmall(Array(repeating: ["a", "b", "c", "d"], count: 10)))
        XCTAssertFalse(MarkdownTable.isSmall(Array(repeating: ["a", "b", "c", "d"], count: 11)))
    }

    func testTheLineIsTheNearestOneThatReadsTheSame() {
        let places = LinePlaces()
        let lines = ["{", "}", "a", "}"].map { [CodeRun($0)] }
        for index in 0..<4 { places.frames[index] = CGRect(x: 0, y: index * 20, width: 100, height: 18) }
        XCTAssertEqual(places.line(at: 69, reading: "}", of: lines), 3)
        XCTAssertEqual(places.line(at: 31, reading: "}", of: lines), 1)
        XCTAssertNil(places.line(at: 0, reading: "b", of: lines))
    }

    /// The parts of UIKit this stands on: a text that is only read has the item, a field has not.
    func testWhatIsSelected() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        let text = UITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        window.rootViewController?.view.addSubview(text)
        text.text = "Xin chào 🎉 bạn"
        text.isEditable = false
        text.becomeFirstResponder()
        XCTAssertNil(SelectionMenu.selected(in: window), "nothing is selected")
        text.selectedRange = NSRange(location: 4, length: 7)
        let selected = try XCTUnwrap(SelectionMenu.selected(in: window))
        XCTAssertEqual(selected.words, "chào 🎉")
        XCTAssertEqual(selected.all, text.text)
        XCTAssertNil(SelectionMenu.action(for: selected), "no page around it takes it")
        let marker = SelectionPlace.Marker(frame: window.bounds)
        var taken = ""
        marker.perform = { selected, _ in { taken = selected.words } }
        window.rootViewController?.view.insertSubview(marker, at: 0)
        SelectionMenu.add(marker)
        SelectionMenu.action(for: selected)?()
        XCTAssertEqual(taken, "chào 🎉")
        text.isEditable = true
        XCTAssertNil(SelectionMenu.selected(in: window), "a field")
        window.isHidden = true
    }
}
