import XCTest
@testable import ZptahUI
@testable import ZptahWire

/// The JSON is shaped like web/protocol/src/methods.ts (`WorkspaceListResultSchema`) and turnItems.ts.
final class WireTests: XCTestCase {
    private func object(_ text: String) throws -> Wire.Object { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Wire.Object) }

    func testWorkspace() throws {
        let workspace = Wire.workspace(try object("""
        {"projects":[{"id":"p","name":"storefront","path":"/x"}],
         "monos":[{"id":"m1","name":"Pixel","mascot":"ghost","color":"#f4bf25","status":"needs-you","lastMessage":"Two\\nlines :emo[happy]","lastActiveAt":1800000000000},
                  {"id":"m2","name":"Old","mascot":"unicorn","color":"red"},
                  {"id":"m3","name":"Busy","status":"working","unread":2},
                  {"id":"m4","name":"New","unread":2},
                  {"name":"no id"}],
         "sessions":[{"id":"s1","projectId":"p","title":"A","branch":"main","updatedAt":1800000000000,"busy":true},
                     {"id":"s2","projectId":"p","title":"B","branch":"x","updatedAt":1800000000000,"waiting":"question","target":{"kind":"sandbox"}},
                     {"id":"s3","projectId":"gone","title":"C","branch":"","updatedAt":1800000000000},
                     {"id":"s4","projectId":"p","title":"D","branch":"y","updatedAt":1800000000000,"waiting":"approval","monoId":"m1"}],
         "folders":[{"id":"f","projectId":"p","name":"Folder","sessionIds":["s1"]}],
         "somethingNew":{"a":1}}
        """))
        XCTAssertEqual(workspace.monos.map(\.name), ["Pixel", "Old", "Busy", "New"])
        XCTAssertEqual(workspace.monos[0].look, MonoLook(.ghost, MonoLook.yellow))
        XCTAssertEqual(workspace.monos[0].line, "Two lines")
        XCTAssertEqual(workspace.monos[1].look, MonoLook(.ghost, MonoLook.blue), "an unknown mascot and colour")
        XCTAssertEqual(workspace.monos[1].line, "No messages yet")
        XCTAssertEqual(workspace.monos.map(\.activity), [.needsYou, .idle, .working, .unread(2)])
        XCTAssertEqual(workspace.sessions.map(\.id), ["s1", "s2", "s3"], "what a Mono started is not in the list")
        let waitingSince = workspace.inbox.map { item -> Date? in if case .waiting(let waiting) = item { waiting.at } else { nil } }
        XCTAssertEqual(waitingSince, Array(repeating: Date(timeIntervalSince1970: 1_800_000_000), count: 3), "a waiting row has the time its chat changed")
        XCTAssertEqual(workspace.sessions.map(\.status), [.working, .needsYou, .idle])
        XCTAssertEqual(workspace.sessions.map(\.subtitle), ["storefront · main", "storefront · cloud", ""])
        XCTAssertEqual(workspace.folders, [SessionFolder(id: "f", name: "Folder", sessionIds: ["s1"], projectId: "p")])
        XCTAssertEqual(workspace.inbox.map(\.id), ["waiting:mono:m1", "waiting:session:s2", "waiting:session:s4"])
        XCTAssertEqual(workspace.inbox.filter(\.isQuestion).count, 1)
    }

    func testAMonoThatNeedsYouSaysWhyAndIsNotCalledAnApproval() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let resets = (now.timeIntervalSince1970 + 3600) * 1000
        func list(_ why: Wire.Object?) -> Wire.Workspace {
            var mono: Wire.Object = ["id": "m", "name": "Mono", "status": "needs-you", "lastMessage": "Done"]
            mono["needsYou"] = why
            return Wire.workspace(["monos": [mono]], now: now)
        }
        func item(_ workspace: Wire.Workspace) -> InboxItem.Waiting? {
            if case .waiting(let waiting)? = workspace.inbox.first { waiting } else { nil }
        }
        // An older computer says no reason.
        let unsaid = list(nil)
        XCTAssertEqual(item(unsaid)?.kind, .other)
        XCTAssertEqual(item(unsaid)?.subtitle, "Needs you")
        XCTAssertEqual(unsaid.monos.first?.wait, .unknown)
        XCTAssertEqual(Format.waiting(unsaid.inbox), "Mono · Needs you")

        let resumes = list(["reason": "usageLimit", "resetsAt": resets, "resumeAtReset": true])
        XCTAssertTrue(resumes.inbox.isEmpty, "nothing is asked of anyone")
        XCTAssertEqual(resumes.monos.first?.activity, .idle)
        XCTAssertTrue(resumes.monos.first?.line.hasPrefix("Out of usage until ") == true)

        let stops = list(["reason": "usageLimit", "resetsAt": resets, "resumeAtReset": false])
        XCTAssertEqual(stops.monos.first?.activity, .needsYou)
        XCTAssertEqual(item(stops)?.kind, .other)
        XCTAssertTrue(item(stops)?.subtitle.hasPrefix("Out of usage until ") == true)

        XCTAssertEqual(item(list(["reason": "approval"]))?.kind, .approval)
        XCTAssertEqual(item(list(["reason": "question"]))?.kind, .question)
        XCTAssertEqual(item(list(["reason": "browser"]))?.kind, .other)
        XCTAssertEqual(item(list(["reason": "something new"]))?.subtitle, "Needs you")
        XCTAssertEqual(Format.waiting(list(["reason": "approval"]).inbox + stops.inbox), "1 approval and 1 other")
    }

    func testEmptyOrBrokenJSONIsAnEmptyWorkspace() {
        for json in [[:], ["monos": "x", "sessions": 3]] as [Wire.Object] {
            let workspace = Wire.workspace(json)
            XCTAssertTrue(workspace.monos.isEmpty && workspace.sessions.isEmpty && workspace.inbox.isEmpty)
        }
    }

    func testChat() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let turns = try object("""
        {"turns":[{"id":"t1","stampAt":1800000000000,"items":[
          {"type":"user","id":"u","text":"Run it","attachments":2},
          {"type":"header","id":"h","live":false,"durationMs":124000,"entries":[{"type":"phase","title":"Read files","steps":[{"id":"1"},{"id":"2"}]},{"type":"prose","text":"x"},{"type":"phase","steps":[{"id":"3"}]}]},
          {"type":"text","id":"x","text":"Done"},
          {"type":"notice","id":"n","text":"Boom","error":true},
          {"type":"hologram","id":"z"}]},
         {"id":"t2","items":[{"type":"header","id":"h","live":true,"entries":[]}]}]}
        """)["turns"] as? [Wire.Object]
        let session = Wire.chat(turns: try XCTUnwrap(turns), speaker: nil, now: now)
        guard case .work(_, _, let detail) = session[2].content else { return XCTFail("no work line") }
        XCTAssertEqual(detail?.headline, "Worked for 2m 4s")
        XCTAssertEqual(session.map(\.content), [
            .day("Today"), .user("Run it"), .work("Worked for 2m 4s · 3 steps", running: false, detail: detail),
            .text("Done"), .notice("Boom", isError: true), .work("Working…", running: true),
        ])
        XCTAssertEqual(session[1].own?.files, 2)
        XCTAssertEqual(Set(session.map(\.id)).count, session.count, "ids are unique across turns")

        let mono = MonoSummary(id: "m", name: "Pixel", look: MonoLook(.cat, MonoLook.green), line: "", activity: .idle, at: nil)
        let chat = Wire.chat(turns: try XCTUnwrap(turns), speaker: mono, now: now)
        XCTAssertEqual(chat[2].content, .speaker(name: "Pixel", look: mono.look, time: ""))
    }
}
